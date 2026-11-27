import Foundation
#if canImport(CoreGraphics)
import CoreGraphics // CGRect/CGPoint conformances & helpers on Darwin (Foundation provides them on Linux)
#endif

/// The editable state of an annotated screenshot: the annotations drawn on top of a base image.
/// The base image itself is not part of the document; annotations reference it by pixel coordinates.
public struct AnnotationDocument: Codable, Equatable {
    public var canvasSize: CGSize
    /// Back-to-front drawing order.
    public private(set) var annotations: [Annotation] = []
    /// The part of the canvas that is shown and exported, in image pixels. `nil` means the whole
    /// canvas. Cropping is non-destructive: annotations keep full-canvas coordinates, so a crop
    /// can be widened again later.
    public private(set) var cropRect: CGRect?
    /// A frame drawn around the screenshot on export ("beautify"), or `nil` for none.
    public var background: BackgroundSettings?
    /// Encoded pictures (PNG) used by `.image` annotations, by ID.
    public private(set) var images: [UUID: Data] = [:]

    public init(canvasSize: CGSize, annotations: [Annotation] = [], cropRect: CGRect? = nil) {
        self.canvasSize = canvasSize
        self.annotations = annotations
        setCrop(cropRect)
    }

    private enum CodingKeys: String, CodingKey {
        case canvasSize, annotations, cropRect, background, images
    }

    /// Keys added after the first version are optional, so older documents still open.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        canvasSize = try c.decode(CGSize.self, forKey: .canvasSize)
        annotations = try c.decodeIfPresent([Annotation].self, forKey: .annotations) ?? []
        cropRect = try c.decodeIfPresent(CGRect.self, forKey: .cropRect)
        background = try c.decodeIfPresent(BackgroundSettings.self, forKey: .background)
        images = try c.decodeIfPresent([UUID: Data].self, forKey: .images) ?? [:]
    }

    public var bounds: CGRect { CGRect(origin: .zero, size: canvasSize) }

    /// Adds a picture to the right of the canvas, growing the canvas to fit, and returns its
    /// annotation. `size` is the picture's size in canvas pixels. A crop grows to include it.
    @discardableResult
    public mutating func appendImage(_ data: Data, size: CGSize) -> Annotation {
        let id = UUID()
        let rect = CGRect(x: canvasSize.width, y: 0, width: size.width, height: size.height)
        images[id] = data
        canvasSize = CGSize(width: canvasSize.width + size.width, height: max(canvasSize.height, size.height))
        if let cropRect { setCrop(cropRect.union(rect)) }
        let annotation = Annotation(shape: .image(id, rect), style: AnnotationStyle())
        add(annotation)
        return annotation
    }

    /// The region that is shown and exported: the crop, or the whole canvas.
    public var visibleRect: CGRect { cropRect ?? bounds }

    /// Crops the canvas to `rect`, clipped to the canvas and snapped to whole pixels.
    /// `nil`, an empty rect or one covering the whole canvas removes the crop.
    public mutating func setCrop(_ rect: CGRect?) {
        guard let rect, let normalized = CropGeometry.normalized(rect, within: bounds), normalized != bounds else {
            cropRect = nil
            return
        }
        cropRect = normalized
    }

    public mutating func add(_ annotation: Annotation) {
        annotations.append(annotation)
    }

    public mutating func update(_ annotation: Annotation) {
        guard let index = annotations.firstIndex(where: { $0.id == annotation.id }) else { return }
        annotations[index] = annotation
    }

    public mutating func remove(id: UUID) {
        for annotation in annotations where annotation.id == id {
            if case let .image(imageID, _) = annotation.shape { images[imageID] = nil }
        }
        annotations.removeAll { $0.id == id }
    }

    public mutating func bringToFront(id: UUID) {
        guard let index = annotations.firstIndex(where: { $0.id == id }) else { return }
        annotations.append(annotations.remove(at: index))
    }

    public func annotation(withID id: UUID) -> Annotation? {
        annotations.first { $0.id == id }
    }

    /// Topmost annotation whose bounds (grown by `tolerance`) contain `point`.
    public func annotation(at point: CGPoint, tolerance: Double = 8) -> Annotation? {
        annotations.last { $0.bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point) }
    }

    /// The number the next counter badge should show.
    public var nextCounterNumber: Int {
        let numbers = annotations.compactMap { annotation -> Int? in
            if case let .counter(n, _) = annotation.shape { return n }
            return nil
        }
        return (numbers.max() ?? 0) + 1
    }
}
