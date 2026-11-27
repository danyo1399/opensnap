import AppKit
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import OpenSnapCore

/// Everything needed to draw the editor's output: the annotated screenshot region and, optionally,
/// the background around it. The canvas and export both draw a `Composition`, so they match.
///
/// Output space is pixels with a top-left origin. Without a background it is just `region`, moved
/// to the origin.
public struct Composition {
    public var baseImage: CGImage
    public var annotations: [Annotation]
    /// Decoded pictures for `.image` annotations.
    public var images: [UUID: CGImage]
    /// The part of the screenshot to show, in image pixels.
    public var region: CGRect
    public var background: BackgroundSettings?
    /// Pixels per point of the capture, for background lengths.
    public var scale: CGFloat
    /// Colour of the inset margin (the screenshot's edge colour).
    public var insetColor: RGBAColor
    /// How the editor canvas draws the screenshot. Export leaves this `nil` and draws `baseImage`.
    public var screenImage: ScreenImage?

    /// The screenshot as the editor canvas draws it.
    public struct ScreenImage {
        /// `baseImage`, or a copy resampled for the screen. Drawn stretched over `baseImage`'s bounds.
        public var image: CGImage
        public var interpolation: CGInterpolationQuality

        public init(image: CGImage, interpolation: CGInterpolationQuality) {
            self.image = image
            self.interpolation = interpolation
        }
    }

    public init(
        baseImage: CGImage,
        annotations: [Annotation],
        region: CGRect,
        background: BackgroundSettings? = nil,
        scale: CGFloat = 1,
        insetColor: RGBAColor = .white,
        images: [UUID: CGImage] = [:]
    ) {
        self.baseImage = baseImage
        self.annotations = annotations
        self.images = images
        self.region = region
        self.background = background
        self.scale = scale
        self.insetColor = insetColor
    }

    public var layout: BackgroundLayout? {
        background.map { BackgroundLayout(imageSize: region.size, settings: $0, scale: Double(scale)) }
    }

    public var outputSize: CGSize { layout?.canvasSize ?? region.size }

    /// Where `region`'s origin lands in output space.
    public var imageOrigin: CGPoint { layout?.imageRect.origin ?? .zero }

    /// Converts an output-space point to image pixels.
    public func imagePoint(fromOutput point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - imageOrigin.x + region.minX, y: point.y - imageOrigin.y + region.minY)
    }

    /// Converts an image-pixel point to output space (the inverse of `imagePoint(fromOutput:)`).
    public func outputPoint(fromImage point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - region.minX + imageOrigin.x, y: point.y - region.minY + imageOrigin.y)
    }
}

public extension AnnotationRenderer {
    /// Draws `composition` into a context whose space is output pixels with a top-left origin.
    /// `extraDrawing` runs in image-pixel space after the annotations (the editor's selection chrome).
    static func draw(_ composition: Composition, in context: CGContext, extraDrawing: ((CGContext) -> Void)? = nil) {
        let region = composition.region
        let imageBounds = CGRect(x: 0, y: 0, width: composition.baseImage.width, height: composition.baseImage.height)

        context.saveGState()
        defer { context.restoreGState() }

        if let background = composition.background, let layout = composition.layout {
            let canvas = CGRect(origin: .zero, size: layout.canvasSize)
            drawFill(background.fill, in: canvas, screenshot: composition.baseImage, context: context)

            let radius = min(CGFloat(background.cornerRadius) * composition.scale, layout.frame.width / 2, layout.frame.height / 2)
            let framePath = CGPath(roundedRect: layout.frame, cornerWidth: radius, cornerHeight: radius, transform: nil)

            // Shadow: drawn by filling the frame shape once with a shadow set.
            if background.shadow > 0 {
                context.saveGState()
                let deviceScale = hypot(context.ctm.a, context.ctm.b)
                let blur = CGFloat(8 + 72 * background.shadow) * composition.scale * deviceScale
                context.setShadow(offset: .zero, blur: blur, color: CGColor(gray: 0, alpha: 0.25 + 0.4 * background.shadow))
                context.addPath(framePath)
                context.setFillColor(composition.insetColor.cgColor)
                context.fillPath()
                context.restoreGState()
            }

            context.addPath(framePath)
            context.clip()
            context.setFillColor(composition.insetColor.cgColor)
            context.fill(layout.frame)
            context.translateBy(x: layout.imageRect.minX - region.minX, y: layout.imageRect.minY - region.minY)
        } else {
            context.translateBy(x: -region.minX, y: -region.minY)
        }

        context.clip(to: region)
        if let screen = composition.screenImage {
            context.saveGState()
            context.interpolationQuality = screen.interpolation
            drawImage(screen.image, in: imageBounds, context: context)
            context.restoreGState()
        } else {
            drawImage(composition.baseImage, in: imageBounds, context: context)
        }
        draw(composition.annotations, baseImage: composition.baseImage, images: composition.images, in: context)
        extraDrawing?(context)
    }

    /// Renders `composition` to a bitmap.
    static func flatten(_ composition: Composition) -> CGImage? {
        let size = composition.outputSize
        let width = Int(size.width.rounded()), height = Int(size.height.rounded())
        guard width > 0, height > 0 else { return nil }
        let colorSpace = composition.baseImage.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
            ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        draw(composition, in: context)
        return context.makeImage()
    }

    // MARK: Fills

    static func drawFill(_ fill: BackgroundFill, in rect: CGRect, screenshot: CGImage, context: CGContext) {
        switch fill {
        case let .color(color):
            context.setFillColor(color.cgColor)
            context.fill(rect)

        case let .gradient(gradient):
            drawGradient(gradient, in: rect, context: context)

        case let .image(url):
            if let image = FillImageCache.shared.image(for: url, blurred: false) {
                drawAspectFill(image, in: rect, context: context)
            } else {
                drawGradient(GradientFill.presets[0], in: rect, context: context)
            }

        case let .blurredImage(url):
            if let image = FillImageCache.shared.image(for: url, blurred: true) {
                drawAspectFill(image, in: rect, context: context)
            } else {
                drawGradient(GradientFill.presets[0], in: rect, context: context)
            }

        case .blurredScreenshot:
            if let image = FillImageCache.shared.blurred(screenshot) {
                drawAspectFill(image, in: rect, context: context)
            }
        }
    }

    static func drawGradient(_ gradient: GradientFill, in rect: CGRect, context: CGContext) {
        let colors = gradient.colors.map(\.cgColor) as CFArray
        let count = max(gradient.colors.count - 1, 1)
        let locations = (0...count).map { CGFloat($0) / CGFloat(count) }
        guard let cgGradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: locations) else { return }
        let (start, end) = gradient.endpoints(in: rect)
        context.saveGState()
        context.clip(to: rect)
        context.drawLinearGradient(cgGradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    /// Draws `image` scaled to cover `rect`, centred and cropped.
    static func drawAspectFill(_ image: CGImage, in rect: CGRect, context: CGContext) {
        let scale = max(rect.width / CGFloat(image.width), rect.height / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        let target = CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
        context.saveGState()
        context.clip(to: rect)
        context.interpolationQuality = .high
        drawImage(image, in: target, context: context)
        context.restoreGState()
    }
}

/// Loads, downsizes and blurs background images once, so the live canvas can redraw cheaply.
final class FillImageCache: @unchecked Sendable {
    static let shared = FillImageCache()

    private let lock = NSLock()
    private var images: [String: CGImage] = [:]
    private var screenshotBlur: (image: CGImage, blurred: CGImage)?
    private let ciContext = CIContext(options: [.cacheIntermediates: false])

    /// Longest side of cached fills. Backgrounds are soft, so this is plenty even for 5K exports.
    private let maxPixelSize = 2400

    func image(for url: URL, blurred: Bool) -> CGImage? {
        let key = "\(blurred ? "blur" : "plain"):\(url.absoluteString)"
        lock.lock()
        if let cached = images[key] { lock.unlock(); return cached }
        lock.unlock()

        guard let image = Self.loadThumbnail(url, maxPixelSize: maxPixelSize) else { return nil }
        let result = blurred ? blur(image) ?? image : image
        lock.lock()
        images[key] = result
        lock.unlock()
        return result
    }

    func blurred(_ screenshot: CGImage) -> CGImage? {
        lock.lock()
        if let cached = screenshotBlur, cached.image === screenshot { lock.unlock(); return cached.blurred }
        lock.unlock()
        guard let blurred = blur(screenshot) else { return nil }
        lock.lock()
        screenshotBlur = (screenshot, blurred)
        lock.unlock()
        return blurred
    }

    /// A small thumbnail for the background panel.
    static func loadThumbnail(_ url: URL, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Downscales to ~600 px first: a heavy blur doesn't need more detail, and it keeps this fast.
    private func blur(_ image: CGImage) -> CGImage? {
        let input = CIImage(cgImage: image)
        let factor = min(1, 600 / max(input.extent.width, input.extent.height))
        let small = input.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
        let filter = CIFilter.gaussianBlur()
        filter.inputImage = small.clampedToExtent()
        filter.radius = 24
        guard let output = filter.outputImage?.cropped(to: small.extent) else { return nil }
        return ciContext.createCGImage(output, from: small.extent)
    }
}

/// Pixel measurements on the screenshot, for the background inset.
public enum ImageAnalysis {
    /// The average colour of the outermost pixels of `region`.
    public static func edgeColor(of image: CGImage, region: CGRect) -> RGBAColor {
        guard let pixels = Pixels(image, region: region) else { return .white }
        var sum = (r: 0.0, g: 0.0, b: 0.0), count = 0.0
        func add(_ x: Int, _ y: Int) {
            let p = pixels[x, y]
            sum.r += p.r; sum.g += p.g; sum.b += p.b; count += 1
        }
        for x in 0..<pixels.width { add(x, 0); add(x, pixels.height - 1) }
        for y in 0..<pixels.height { add(0, y); add(pixels.width - 1, y) }
        guard count > 0 else { return .white }
        return RGBAColor(red: sum.r / count, green: sum.g / count, blue: sum.b / count)
    }

    /// The bounding box, in image pixels, of pixels inside `region` that differ from `background`
    /// by more than `tolerance` (0...1 per channel). `nil` if everything matches.
    public static func contentBounds(of image: CGImage, region: CGRect, background: RGBAColor, tolerance: Double = 0.06) -> CGRect? {
        guard let pixels = Pixels(image, region: region) else { return nil }
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        for y in 0..<pixels.height {
            for x in 0..<pixels.width {
                let p = pixels[x, y]
                if abs(p.r - background.red) > tolerance || abs(p.g - background.green) > tolerance || abs(p.b - background.blue) > tolerance {
                    minX = min(minX, x); maxX = max(maxX, x)
                    minY = min(minY, y); maxY = max(maxY, y)
                }
            }
        }
        guard maxX >= 0 else { return nil }
        // Back to image pixels (the buffer may be downsampled).
        let sx = pixels.region.width / CGFloat(pixels.width), sy = pixels.region.height / CGFloat(pixels.height)
        return CGRect(
            x: pixels.region.minX + CGFloat(minX) * sx,
            y: pixels.region.minY + CGFloat(minY) * sy,
            width: CGFloat(maxX - minX + 1) * sx,
            height: CGFloat(maxY - minY + 1) * sy
        ).integral.intersection(pixels.region)
    }

    /// RGBA8 copy of a region, downsampled so the longest side is at most 1200 px.
    private struct Pixels {
        let width: Int
        let height: Int
        let region: CGRect
        private let data: [UInt8]

        init?(_ image: CGImage, region: CGRect) {
            let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            let region = region.integral.intersection(bounds)
            guard !region.isEmpty, let cropped = image.cropping(to: region) else { return nil }
            let factor = min(1, 1200 / max(region.width, region.height))
            // Locals, not `self.width`: the closure below can't capture `self` before init finishes.
            let w = max(1, Int(region.width * factor))
            let h = max(1, Int(region.height * factor))
            var buffer = [UInt8](repeating: 0, count: w * h * 4)
            let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
                guard let context = CGContext(
                    data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { return false }
                context.interpolationQuality = .medium
                context.draw(cropped, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard drawn else { return nil }
            width = w
            height = h
            self.region = region
            data = buffer
        }

        /// Pixel at (x, y) from the top-left, components 0...1.
        subscript(x: Int, y: Int) -> (r: Double, g: Double, b: Double) {
            // CGContext memory starts at the top row.
            let i = (y * width + x) * 4
            return (Double(data[i]) / 255, Double(data[i + 1]) / 255, Double(data[i + 2]) / 255)
        }
    }
}
