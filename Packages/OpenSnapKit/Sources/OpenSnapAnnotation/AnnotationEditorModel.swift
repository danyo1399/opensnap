import CoreGraphics
import Foundation
import ImageIO
import Observation
import OpenSnapCore

/// State and gesture handling for the annotation editor. Points are in image pixels (top-left origin).
@MainActor
@Observable
public final class AnnotationEditorModel {
    public let baseImage: CGImage
    /// Backing scale the image was captured at, so exports keep the right DPI.
    public let scale: CGFloat

    public private(set) var history: UndoHistory<AnnotationDocument>
    public var tool: AnnotationTool = .arrow
    public var style = AnnotationStyle()
    public private(set) var selectedID: UUID?
    /// The text being typed on the canvas, if any. Its annotation is hidden from `visibleAnnotations`
    /// while the canvas shows an editable field in its place.
    public var textEdit: TextEdit?
    /// How the canvas is scaled. `.fixed(1)` is 100%: the image at its point size.
    public var zoom: ZoomLevel = .fit
    /// Room the canvas has in the window, in points. Set by the view; `.fit` scales to it.
    public var canvasAvailableSize: CGSize = .zero
    /// The document as last saved, to tell whether closing would lose changes.
    private var savedDocument: AnnotationDocument

    /// Saved background presets and wallpapers. Changes are reported through `onLibraryChanged`.
    public private(set) var backgroundLibrary: BackgroundLibrary
    public var onLibraryChanged: ((BackgroundLibrary) -> Void)?
    public var isBackgroundPanelShown = false
    /// Remembered per-tool styles and color inspector format. Changes are reported through
    /// `onAnnotationPreferencesChanged`.
    public private(set) var annotationPreferences: AnnotationPreferences
    public var onAnnotationPreferencesChanged: ((AnnotationPreferences) -> Void)?
    /// Background shown while a slider is being dragged, committed as one undo step when it ends.
    private var liveBackground: BackgroundSettings?
    /// Edge colour and content bounds of the cropped region, measured once per crop.
    @ObservationIgnored private var analysis: (region: CGRect, edge: RGBAColor, content: CGRect?)?
    /// Decoded pictures for `.image` annotations, by ID.
    @ObservationIgnored private var decodedImages: [UUID: CGImage] = [:]
    /// The screenshot resampled to the canvas's on-screen size, made once per size.
    @ObservationIgnored private var resampledImage: (size: CGSize, image: CGImage)?
    /// Cached flattened image sampler for Color Inspector hover performance.
    @ObservationIgnored private var cachedSampler: (document: AnnotationDocument, viewport: CGRect, background: BackgroundSettings?, sampler: PixelSampler)?

    /// Current pixel under the Color Inspector cursor, and the most recently picked color.
    public private(set) var hoveredPixel: InspectedPixel?
    public private(set) var pickedColor: RGBAColor?

    /// The crop rectangle being dragged with the crop tool, before it is committed.
    private var cropDraft: CGRect?
    /// The handle grabbed at the start of a crop drag; `nil` while drawing a new crop.
    private var cropHandle: CropHandle?
    private var toolBeforeCrop: AnnotationTool = .arrow
    private var toolBeforeColorInspector: AnnotationTool = .arrow

    /// Whether a canvas drag (drawing, moving, resizing, or cropping) is currently in progress.
    public var isDragging: Bool { dragStart != nil }

    /// The shape being drawn by an in-progress drag.
    private var draft: Annotation?
    private var dragStart: CGPoint?
    private var moveOffset: CGSize = .zero
    private var hasMovedSelection = false
    /// The handle of the selected annotation being dragged, and how far.
    private var resizeHandle: AnnotationHandle?
    private var resizeOffset: CGSize = .zero
    /// Whether the annotation under the pointer was already selected when the drag began, so a
    /// plain click on a selected text starts editing it.
    private var clickedSelectedAnnotation = false
    /// Whether this drag began by committing a text edit, so the click only ends typing unless
    /// it landed on another text annotation.
    private var dragEndedTextEdit = false
    private var committedTextEditID: UUID?

    public init(
        image: CGImage,
        scale: CGFloat,
        backgroundLibrary: BackgroundLibrary = BackgroundLibrary(),
        annotationPreferences: AnnotationPreferences = AnnotationPreferences()
    ) {
        self.baseImage = image
        self.scale = scale
        self.backgroundLibrary = backgroundLibrary
        self.annotationPreferences = annotationPreferences
        let document = AnnotationDocument(canvasSize: CGSize(width: image.width, height: image.height))
        self.history = UndoHistory(document)
        self.savedDocument = document
        self.style = annotationPreferences.style(for: tool.rawValue).annotationStyle(scale: Double(scale))
    }

    public var document: AnnotationDocument { history.current }
    public var imageSize: CGSize { document.canvasSize }

    /// The image-pixel region the canvas shows. The crop tool shows the whole image so the crop
    /// can grow again; every other tool shows only the cropped part (trimmed further when the
    /// background auto-balances).
    public var viewport: CGRect {
        guard tool != .crop else { return document.bounds }
        if let background = displayedBackground, background.autoBalance, background.inset > 0,
           let content = measurements.content {
            return BackgroundLayout.balancedRegion(content: content, within: document.visibleRect)
        }
        return document.visibleRect
    }

    /// The background as currently shown (including a slider being dragged). Hidden while cropping.
    public var displayedBackground: BackgroundSettings? {
        tool == .crop ? nil : liveBackground ?? document.background
    }

    /// What the canvas draws: `annotations` over the shown region, inside the background.
    public func composition(annotations: [Annotation]) -> Composition {
        Composition(
            baseImage: baseImage,
            annotations: annotations,
            region: viewport,
            background: displayedBackground,
            scale: scale,
            insetColor: measurements.edge,
            images: images
        )
    }

    /// The document's pictures, decoded once each.
    private var images: [UUID: CGImage] {
        for (id, data) in document.images where decodedImages[id] == nil {
            if let source = CGImageSourceCreateWithData(data as CFData, nil),
               let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                decodedImages[id] = image
            }
        }
        return decodedImages
    }

    private var measurements: (edge: RGBAColor, content: CGRect?) {
        let region = document.visibleRect
        if let analysis, analysis.region == region { return (analysis.edge, analysis.content) }
        let edge = ImageAnalysis.edgeColor(of: baseImage, region: region)
        let content = ImageAnalysis.contentBounds(of: baseImage, region: region, background: edge)
        analysis = (region, edge, content)
        return (edge, content)
    }

    /// The crop outline to draw while the crop tool is active.
    public var editingCropRect: CGRect { cropDraft ?? document.visibleRect }

    /// The zoom actually in effect (1 = 100%), with `.fit` resolved against the window.
    public var displayScale: Double {
        let output = composition(annotations: []).outputSize
        let pointSize = CGSize(width: output.width / scale, height: output.height / scale)
        return zoom.scale(fitScale: ZoomLevel.fitScale(content: pointSize, available: canvasAvailableSize))
    }

    /// On-screen points per image pixel. Crop handles use it to keep a constant on-screen hit size.
    public var pointsPerPixel: CGFloat { CGFloat(displayScale) / max(scale, 1) }

    /// The screenshot as the canvas should draw it when one image pixel covers
    /// `devicePixelsPerImagePixel` screen pixels. Below 100% that is a copy resampled once to the
    /// exact on-screen size, so it maps pixel for pixel instead of being shrunk (and softened) by
    /// Core Graphics on every redraw.
    public func screenImage(devicePixelsPerImagePixel: CGSize) -> Composition.ScreenImage {
        let size = CGSize(width: baseImage.width, height: baseImage.height)
        switch ScreenGeometry.canvasImageScaling(imagePixels: size, devicePixelsPerImagePixel: devicePixelsPerImagePixel) {
        case .pixelExact:
            return Composition.ScreenImage(image: baseImage, interpolation: .none)
        case .enlarged:
            return Composition.ScreenImage(image: baseImage, interpolation: .high)
        case let .reduced(pixelSize):
            if let resampledImage, resampledImage.size == pixelSize {
                return Composition.ScreenImage(image: resampledImage.image, interpolation: .none)
            }
            guard let image = ImageResampler.resample(baseImage, to: pixelSize) else {
                return Composition.ScreenImage(image: baseImage, interpolation: .high)
            }
            resampledImage = (pixelSize, image)
            return Composition.ScreenImage(image: image, interpolation: .none)
        }
    }

    public func zoomIn() { zoom = ZoomLevel.zoomedIn(from: displayScale) }
    public func zoomOut() { zoom = ZoomLevel.zoomedOut(from: displayScale) }

    /// Whether the document differs from what was last saved (or from the capture, if never saved).
    public var hasUnsavedChanges: Bool { document != savedDocument }

    public func markSaved() { savedDocument = document }

    /// Size in pixels of the image that Copy/Save produce.
    public var outputSize: CGSize {
        tool == .crop ? editingCropRect.size : exportComposition.outputSize
    }

    private var exportComposition: Composition {
        var result = composition(annotations: document.annotations)
        if tool == .crop {
            // Export what the user will get after cropping, not the crop tool's full-image view.
            result.region = document.visibleRect
            result.background = document.background
        }
        return result
    }

    /// What the canvas should draw right now, including drafts and in-flight moves.
    public var visibleAnnotations: [Annotation] {
        var items = document.annotations
        if let selectedID, let index = items.firstIndex(where: { $0.id == selectedID }) {
            if let resizeHandle {
                items[index] = items[index].resized(resizeHandle, by: resizeOffset)
            } else if moveOffset != .zero {
                items[index] = items[index].translated(by: moveOffset)
            }
        }
        if let textEdit { items.removeAll { $0.id == textEdit.id } }
        if let draft { items.append(draft) }
        return items
    }

    /// Handles of the selected annotation, for drawing.
    public var selectionHandles: [CGPoint] {
        guard tool == .select, let selectedID, let annotation = visibleAnnotations.first(where: { $0.id == selectedID }) else { return [] }
        return annotation.handles.map(\.position)
    }

    /// Whether the arrow-style menu applies: the arrow tool, or a selected arrow.
    public var showsArrowStyle: Bool {
        if tool == .arrow { return true }
        guard let selectedID, case .arrow = document.annotation(withID: selectedID)?.shape else { return false }
        return true
    }

    /// Whether the font-size menu applies: the text/counter tools, an active text edit, or a selected text/counter.
    public var showsFontSize: Bool {
        if tool == .text || tool == .counter || textEdit != nil { return true }
        guard let selectedID, let shape = document.annotation(withID: selectedID)?.shape else { return false }
        switch shape {
        case .text, .counter: return true
        default: return false
        }
    }

    /// Hit size for handles: about 8 points on screen whatever the zoom.
    private var handleTolerance: Double { 8 / Double(max(pointsPerPixel, 0.01)) }

    /// Minimum pointer travel (3 screen points) before a Select-tool click becomes a drag move.
    private var dragThreshold: CGFloat { 3 / max(pointsPerPixel, 0.01) }

    public var selectionBounds: CGRect? {
        guard let selectedID, let annotation = visibleAnnotations.first(where: { $0.id == selectedID }) else { return nil }
        return bounds(of: annotation)
    }

    /// Accurate bounds in image pixels, using `AnnotationRenderer.measuredTextSize` for `.text`.
    public func bounds(of annotation: Annotation) -> CGRect {
        if case let .text(string, origin) = annotation.shape {
            return CGRect(origin: origin, size: AnnotationRenderer.measuredTextSize(string, style: annotation.style))
        }
        return annotation.bounds
    }

    private func annotation(at point: CGPoint, tolerance: Double) -> Annotation? {
        document.annotations.last { bounds(of: $0).insetBy(dx: -tolerance, dy: -tolerance).contains(point) }
    }

    private func textAnnotation(at point: CGPoint, tolerance: Double) -> Annotation? {
        document.annotations.last { annotation in
            guard case .text = annotation.shape else { return false }
            return bounds(of: annotation).insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        }
    }

    // MARK: Gestures

    public func dragChanged(start: CGPoint, current: CGPoint) {
        if dragStart == nil { beginDrag(at: start) }
        let start = dragStart ?? start

        switch tool {
        case .select:
            let delta = CGSize(width: current.x - start.x, height: current.y - start.y)
            if resizeHandle != nil {
                resizeOffset = delta
            } else if selectedID != nil {
                if !hasMovedSelection, hypot(delta.width, delta.height) >= dragThreshold {
                    hasMovedSelection = true
                }
                if hasMovedSelection {
                    moveOffset = delta
                }
            }
        case .arrow:
            draft = make(.arrow(from: start, to: current))
        case .line:
            draft = make(.line(from: start, to: current))
        case .rectangle:
            draft = make(.rectangle(ScreenGeometry.rect(from: start, to: current)))
        case .filledRectangle:
            draft = make(.rectangle(ScreenGeometry.rect(from: start, to: current)))
            draft?.style.isFilled = true
        case .spotlight:
            draft = make(.spotlight(ScreenGeometry.rect(from: start, to: current)))
        case .ellipse:
            draft = make(.ellipse(ScreenGeometry.rect(from: start, to: current)))
        case .highlight:
            draft = make(.highlight(ScreenGeometry.rect(from: start, to: current)))
        case .pixelate:
            draft = make(.pixelate(ScreenGeometry.rect(from: start, to: current)))
        case .blur:
            draft = make(.blur(ScreenGeometry.rect(from: start, to: current)))
        case .freehand:
            if case let .freehand(points) = draft?.shape {
                draft?.shape = .freehand(points + [current])
            } else {
                draft = make(.freehand([start, current]))
            }
        case .crop:
            let delta = CGSize(width: current.x - start.x, height: current.y - start.y)
            if let cropHandle {
                cropDraft = CropGeometry.adjust(document.visibleRect, handle: cropHandle, by: delta, within: document.bounds)
            } else {
                cropDraft = ScreenGeometry.rect(from: start, to: current).intersection(document.bounds)
            }
        case .colorInspector:
            let output = composition(annotations: document.annotations).outputPoint(fromImage: current)
            hoverColorInspector(atOutputPoint: output)
        case .text, .counter:
            break // placed on mouse-up
        }
    }

    public func dragEnded(at point: CGPoint) {
        defer {
            draft = nil
            dragStart = nil
            moveOffset = .zero
            hasMovedSelection = false
            resizeHandle = nil
            resizeOffset = .zero
            cropDraft = nil
            cropHandle = nil
            clickedSelectedAnnotation = false
            dragEndedTextEdit = false
            committedTextEditID = nil
        }

        switch tool {
        case .select:
            guard let selectedID, let annotation = document.annotation(withID: selectedID) else { return }
            if let resizeHandle, resizeOffset != .zero {
                let resized = annotation.resized(resizeHandle, by: resizeOffset)
                history.apply { $0.update(resized) }
            } else if hasMovedSelection, moveOffset != .zero {
                let moved = annotation.translated(by: moveOffset)
                history.apply { $0.update(moved) }
            } else if clickedSelectedAnnotation, case .text = annotation.shape {
                beginEditing(annotation)
            }
        case .text:
            let tolerance = 6 * Double(scale)
            if dragEndedTextEdit {
                if let existing = textAnnotation(at: point, tolerance: tolerance), existing.id != committedTextEditID {
                    beginEditing(existing)
                }
                return
            }
            if let existing = textAnnotation(at: point, tolerance: tolerance) {
                beginEditing(existing)
            } else {
                textEdit = TextEdit(id: UUID(), origin: point, text: "", style: style, isNew: true)
            }
        case .counter:
            commit(make(.counter(document.nextCounterNumber, at: point)))
        case .crop:
            guard let crop = cropDraft, !crop.isNull,
                  crop.width >= CropGeometry.minimumSize, crop.height >= CropGeometry.minimumSize
            else { return } // a click, not a drag
            history.apply { $0.setCrop(crop) }
        case .colorInspector:
            let output = composition(annotations: document.annotations).outputPoint(fromImage: point)
            pickColor(atOutputPoint: output)
        default:
            if let draft, draft.isSignificant { commit(draft) }
        }
    }

    private func beginDrag(at point: CGPoint) {
        dragStart = point
        committedTextEditID = textEdit?.id
        dragEndedTextEdit = textEdit != nil
        commitTextEdit()
        if tool == .select {
            if let selected = selectedID.flatMap(document.annotation(withID:)),
               let handle = selected.handle(at: point, tolerance: handleTolerance) {
                resizeHandle = handle
                return
            }
            let hit = annotation(at: point, tolerance: 6 * Double(scale))
            clickedSelectedAnnotation = hit != nil && hit?.id == selectedID
            selectedID = hit?.id
            if let hit { style = hit.style } // the style controls show the selection's style
        } else {
            selectedID = nil
        }
        if tool == .crop {
            let crop = document.visibleRect
            let tolerance = 8 / max(pointsPerPixel, 0.01)
            let handle = CropGeometry.handle(at: point, in: crop, tolerance: tolerance)
            // Inside an uncropped image there is nothing to move, so a drag there draws a new crop.
            cropHandle = (handle == .interior && document.cropRect == nil) ? nil : handle
        }
    }

    private func make(_ shape: AnnotationShape) -> Annotation {
        Annotation(shape: shape, style: style)
    }

    private func commit(_ annotation: Annotation) {
        history.apply { $0.add(annotation) }
    }

    // MARK: Background

    /// The settings the background panel edits: the shown background, or the last one used.
    public var editableBackground: BackgroundSettings {
        liveBackground ?? document.background ?? backgroundLibrary.lastUsed
    }

    public var hasBackground: Bool { document.background != nil }

    /// Shows or hides the background panel. Opening it on a screenshot without a background adds
    /// the last-used one, as a starting point.
    public func setBackgroundPanelShown(_ shown: Bool) {
        commitTextEdit()
        if shown, tool == .crop { finishCropping() }
        isBackgroundPanelShown = shown
        if shown, document.background == nil { setBackground(backgroundLibrary.lastUsed) }
    }

    /// Sets (or with `nil`, removes) the background as one undo step.
    public func setBackground(_ settings: BackgroundSettings?) {
        liveBackground = nil
        history.apply { $0.background = settings }
        if let settings { updateLibrary { $0.lastUsed = settings } }
    }

    /// Shows `settings` without recording an undo step, e.g. while a slider moves.
    public func previewBackground(_ settings: BackgroundSettings) {
        liveBackground = settings
    }

    public func commitBackgroundPreview() {
        guard let liveBackground else { return }
        setBackground(liveBackground)
    }

    public func savePreset(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let settings = editableBackground
        updateLibrary { $0.presets.append(BackgroundPreset(name: trimmed, settings: settings)) }
    }

    public func deletePreset(_ id: UUID) {
        updateLibrary { $0.presets.removeAll { $0.id == id } }
    }

    /// Adds an image file to the wallpapers and uses it.
    public func addWallpaper(_ url: URL) {
        updateLibrary { library in
            library.wallpapers.removeAll { $0 == url }
            library.wallpapers.append(url)
        }
        var settings = editableBackground
        settings.fill = .image(url)
        setBackground(settings)
    }

    public func removeWallpaper(_ url: URL) {
        updateLibrary { $0.wallpapers.removeAll { $0 == url } }
    }

    private func updateLibrary(_ change: (inout BackgroundLibrary) -> Void) {
        var library = backgroundLibrary
        change(&library)
        guard library != backgroundLibrary else { return }
        backgroundLibrary = library
        onLibraryChanged?(library)
    }

    // MARK: Added images

    /// Adds a picture file beside the screenshot (the canvas grows to fit) and selects it so it can
    /// be moved onto the screenshot or resized. Returns `false` if the file isn't an image.
    @discardableResult
    public func addImage(contentsOf url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url) else { return false }
        return addImage(data: data)
    }

    @discardableResult
    public func addImage(data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return false }
        // Match point sizes: a 144-dpi (Retina) picture on a 1x screenshot is drawn at half its pixels.
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let dpi = properties?[kCGImagePropertyDPIWidth] as? Double ?? 72
        let factor = Double(scale) / max(1, dpi / 72)
        let size = CGSize(width: (Double(image.width) * factor).rounded(), height: (Double(image.height) * factor).rounded())

        commitTextEdit()
        if tool == .crop { finishCropping() }
        var added: Annotation?
        history.apply { added = $0.appendImage(data, size: size) }
        if let added, case let .image(id, _) = added.shape {
            decodedImages[id] = image
            tool = .select
            selectedID = added.id
        }
        return true
    }

    // MARK: Text editing

    /// Text typed on the canvas before it becomes (or updates) an annotation.
    public struct TextEdit: Equatable {
        public var id: UUID
        /// Top-left of the text, in image pixels.
        public var origin: CGPoint
        public var text: String
        public var style: AnnotationStyle
        /// `false` when editing an existing annotation.
        public var isNew: Bool
    }

    private func beginEditing(_ annotation: Annotation) {
        guard case let .text(string, origin) = annotation.shape else { return }
        selectedID = nil
        style = annotation.style
        textEdit = TextEdit(id: annotation.id, origin: origin, text: string, style: annotation.style, isNew: false)
    }

    /// Turns the text being typed into an annotation (one undo step). Empty text adds nothing, and
    /// emptying an existing text deletes it.
    public func commitTextEdit() {
        guard let edit = textEdit else { return }
        textEdit = nil
        let text = edit.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let annotation = Annotation(id: edit.id, shape: .text(text, at: edit.origin), style: edit.style)
        switch (edit.isNew, text.isEmpty) {
        case (true, true): break
        case (true, false): commit(annotation)
        case (false, true): history.apply { $0.remove(id: edit.id) }
        case (false, false): history.apply { $0.update(annotation) }
        }
        if tool.remembersStyle {
            style = annotationPreferences.style(for: tool.rawValue).annotationStyle(scale: Double(scale))
        }
    }

    /// Esc: finishes typing, leaves the crop tool, or exits the Color Inspector.
    public func escape() {
        if textEdit != nil {
            commitTextEdit()
        } else if tool == .crop {
            finishCropping()
        } else if tool == .colorInspector {
            finishColorInspecting()
        }
    }

    // MARK: Color Inspector

    public var colorInspectorFormat: ColorFormat {
        annotationPreferences.colorInspectorFormat
    }

    public var activeInspectedColor: RGBAColor? {
        hoveredPixel?.color ?? pickedColor
    }

    public func setColorInspectorFormat(_ format: ColorFormat) {
        updateAnnotationPreferences { $0.colorInspectorFormat = format }
    }

    public func inspectColor(atOutputPoint point: CGPoint) -> InspectedPixel? {
        guard let sampler = pixelSampler() else { return nil }
        return sampler.inspect(at: point)
    }

    public func hoverColorInspector(atOutputPoint point: CGPoint) {
        hoveredPixel = inspectColor(atOutputPoint: point)
    }

    public func endColorInspectorHover() {
        hoveredPixel = nil
    }

    @discardableResult
    public func pickColor(atOutputPoint point: CGPoint) -> String? {
        guard let sample = inspectColor(atOutputPoint: point) else { return nil }
        hoveredPixel = sample
        pickedColor = sample.color
        return sample.color.formatted(as: colorInspectorFormat)
    }

    public func finishColorInspecting() {
        guard tool == .colorInspector else { return }
        clearColorInspectorState()
        tool = toolBeforeColorInspector
        if tool.remembersStyle {
            style = annotationPreferences.style(for: tool.rawValue).annotationStyle(scale: Double(scale))
        }
    }

    private func clearColorInspectorState() {
        hoveredPixel = nil
        cachedSampler = nil
    }

    private func pixelSampler() -> PixelSampler? {
        let currentViewport = viewport
        let currentBackground = displayedBackground
        if let cachedSampler,
           cachedSampler.document == document,
           cachedSampler.viewport == currentViewport,
           cachedSampler.background == currentBackground {
            return cachedSampler.sampler
        }
        guard let image = AnnotationRenderer.flatten(composition(annotations: document.annotations)),
              let sampler = PixelSampler(image: image)
        else { return nil }
        cachedSampler = (document, currentViewport, currentBackground, sampler)
        return sampler
    }

    // MARK: Commands

    /// Switches tools from the toolbar. Remembers the tool in use before cropping or inspecting
    /// colors so finishing returns to it, and loads each tool's remembered style.
    public func choose(_ newTool: AnnotationTool) {
        commitTextEdit()
        commitBackgroundPreview()
        if tool == .colorInspector, newTool != .colorInspector {
            clearColorInspectorState()
        }
        if newTool == .crop, tool != .crop { toolBeforeCrop = tool }
        if newTool == .colorInspector, tool != .colorInspector { toolBeforeColorInspector = tool }
        tool = newTool
        selectedID = nil
        if newTool.remembersStyle {
            style = annotationPreferences.style(for: newTool.rawValue).annotationStyle(scale: Double(scale))
        }
    }

    /// Leaves the crop tool, keeping the crop.
    public func finishCropping() {
        guard tool == .crop else { return }
        tool = toolBeforeCrop
    }

    /// Removes the crop so the whole image is shown and exported again.
    public func resetCrop() {
        history.apply { $0.setCrop(nil) }
    }

    public var isCropped: Bool { document.cropRect != nil }

    public var canUndo: Bool { history.canUndo }
    public var canRedo: Bool { history.canRedo }

    public func undo() {
        commitTextEdit()
        history.undo()
        selectedID = nil
    }

    public func redo() {
        commitTextEdit()
        history.redo()
        selectedID = nil
    }

    public func deleteSelection() {
        guard let selectedID else { return }
        history.apply { $0.remove(id: selectedID) }
        self.selectedID = nil
    }

    /// Applies the current style to the selected annotation or active text edit, and persists the
    /// setting for that tool across switches and future sessions.
    public func applyStyleToSelection() {
        textEdit?.style = style
        if let key = activeStyleToolKey() {
            let preset = ToolStylePreset.from(style, scale: Double(scale))
            updateAnnotationPreferences { $0.setStyle(preset, for: key) }
        }
        guard let selectedID, var annotation = document.annotation(withID: selectedID) else { return }
        annotation.style = style
        history.apply { $0.update(annotation) }
    }

    private func activeStyleToolKey() -> String? {
        if textEdit != nil { return AnnotationTool.text.rawValue }
        if let selectedID,
           let annotation = document.annotation(withID: selectedID),
           let shapeTool = AnnotationTool.styleTool(for: annotation.shape) {
            return shapeTool.rawValue
        }
        return tool.remembersStyle ? tool.rawValue : nil
    }

    private func updateAnnotationPreferences(_ change: (inout AnnotationPreferences) -> Void) {
        var updated = annotationPreferences
        change(&updated)
        guard updated != annotationPreferences else { return }
        annotationPreferences = updated
        onAnnotationPreferencesChanged?(updated)
    }

    public func renderedImage() -> CGImage? {
        commitTextEdit()
        return AnnotationRenderer.flatten(exportComposition)
    }
}
