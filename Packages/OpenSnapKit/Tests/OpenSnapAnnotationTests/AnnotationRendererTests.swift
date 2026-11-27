import CoreGraphics
import OpenSnapCore
import OpenSnapPlatform
import XCTest
@testable import OpenSnapAnnotation

final class AnnotationRendererTests: XCTestCase {
    /// A solid white test image.
    private func makeImage(width: Int = 200, height: Int = 100) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    /// RGBA of the pixel at (x, y) measured from the top-left.
    private func pixel(_ image: CGImage, x: Int, y: Int) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: 4)
        data.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            // Shift so the requested pixel lands in our 1x1 bitmap (CG origin is bottom-left).
            context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        }
        return data
    }

    func testFlattenKeepsSize() throws {
        let result = try XCTUnwrap(AnnotationRenderer.flatten(baseImage: makeImage(), annotations: []))
        XCTAssertEqual(result.width, 200)
        XCTAssertEqual(result.height, 100)
    }

    func testFilledRectangleUsesTopLeftOrigin() throws {
        let style = AnnotationStyle(color: RGBAColor(red: 1, green: 0, blue: 0), lineWidth: 1, isFilled: true)
        let rect = Annotation(shape: .rectangle(CGRect(x: 0, y: 0, width: 50, height: 20)), style: style)
        let result = try XCTUnwrap(AnnotationRenderer.flatten(baseImage: makeImage(), annotations: [rect]))

        let topLeft = pixel(result, x: 10, y: 10)
        XCTAssertGreaterThan(topLeft[0], 200)
        XCTAssertLessThan(topLeft[1], 50, "top-left should be red")

        let bottomLeft = pixel(result, x: 10, y: 90)
        XCTAssertGreaterThan(bottomLeft[1], 200, "bottom-left should still be white")
    }

    func testFlattenCropsToRegionAndKeepsAnnotationsInPlace() throws {
        let style = AnnotationStyle(color: RGBAColor(red: 1, green: 0, blue: 0), lineWidth: 1, isFilled: true)
        let rect = Annotation(shape: .rectangle(CGRect(x: 100, y: 40, width: 20, height: 20)), style: style)
        let result = try XCTUnwrap(AnnotationRenderer.flatten(
            baseImage: makeImage(),
            annotations: [rect],
            crop: CGRect(x: 90, y: 30, width: 60, height: 50)
        ))
        XCTAssertEqual(result.width, 60)
        XCTAssertEqual(result.height, 50)

        // The rectangle started at (100, 40) in the full image, so (10, 10) in the crop.
        XCTAssertLessThan(pixel(result, x: 15, y: 15)[1], 50, "annotation should be shifted into the crop")
        XCTAssertGreaterThan(pixel(result, x: 5, y: 5)[1], 200, "outside the annotation stays white")
        XCTAssertGreaterThan(pixel(result, x: 40, y: 40)[1], 200)
    }

    @MainActor
    func testCropToolDrawsMovesAndResetsCrop() throws {
        let model = AnnotationEditorModel(image: makeImage(), scale: 1)
        model.tool = .rectangle
        model.choose(.crop)
        XCTAssertEqual(model.viewport, CGRect(x: 0, y: 0, width: 200, height: 100))

        // Draw a new crop inside the uncropped image.
        model.dragChanged(start: CGPoint(x: 40, y: 20), current: CGPoint(x: 140, y: 80))
        model.dragEnded(at: CGPoint(x: 140, y: 80))
        XCTAssertEqual(model.document.cropRect, CGRect(x: 40, y: 20, width: 100, height: 60))

        // Drag from inside moves it, clamped to the image.
        model.dragChanged(start: CGPoint(x: 90, y: 50), current: CGPoint(x: 200, y: 50))
        model.dragEnded(at: CGPoint(x: 200, y: 50))
        XCTAssertEqual(model.document.cropRect, CGRect(x: 100, y: 20, width: 100, height: 60))

        // Drag the left edge.
        model.dragChanged(start: CGPoint(x: 100, y: 50), current: CGPoint(x: 120, y: 50))
        model.dragEnded(at: CGPoint(x: 120, y: 50))
        XCTAssertEqual(model.document.cropRect, CGRect(x: 120, y: 20, width: 80, height: 60))

        // A click outside the crop changes nothing.
        model.dragChanged(start: CGPoint(x: 10, y: 10), current: CGPoint(x: 10, y: 10))
        model.dragEnded(at: CGPoint(x: 10, y: 10))
        XCTAssertEqual(model.document.cropRect, CGRect(x: 120, y: 20, width: 80, height: 60))

        model.finishCropping()
        XCTAssertEqual(model.tool, .rectangle, "finishing returns to the previous tool")
        XCTAssertEqual(model.viewport, CGRect(x: 120, y: 20, width: 80, height: 60))
        let image = try XCTUnwrap(model.renderedImage())
        XCTAssertEqual(image.width, 80)
        XCTAssertEqual(image.height, 60)

        model.undo()
        XCTAssertEqual(model.document.cropRect, CGRect(x: 100, y: 20, width: 100, height: 60))
        model.resetCrop()
        XCTAssertNil(model.document.cropRect)
        XCTAssertEqual(model.renderedImage()?.width, 200)
    }

    @MainActor
    func testZoomFitsWindowAndSteps() {
        let model = AnnotationEditorModel(image: makeImage(width: 400, height: 200), scale: 2) // 200 × 100 pt
        model.canvasAvailableSize = CGSize(width: 100, height: 100)
        XCTAssertEqual(model.displayScale, 0.5, accuracy: 0.0001)
        XCTAssertEqual(model.pointsPerPixel, 0.25, accuracy: 0.0001)

        model.canvasAvailableSize = CGSize(width: 1000, height: 1000)
        XCTAssertEqual(model.displayScale, 1, accuracy: 0.0001, "fit never enlarges")

        model.zoomIn()
        XCTAssertEqual(model.zoom, .fixed(1.25))
        model.zoomOut()
        model.zoomOut()
        XCTAssertEqual(model.zoom, .fixed(0.75))
    }

    @MainActor
    func testCanvasScreenImageIsResampledToTheOnScreenSize() {
        let base = makeImage(width: 400, height: 200)
        let model = AnnotationEditorModel(image: base, scale: 2)

        let exact = model.screenImage(devicePixelsPerImagePixel: CGSize(width: 1, height: 1))
        XCTAssertTrue(exact.image === base, "at 100% the original is drawn as is")
        XCTAssertEqual(exact.interpolation, .none)

        let reduced = model.screenImage(devicePixelsPerImagePixel: CGSize(width: 0.5, height: 0.5))
        XCTAssertEqual(reduced.image.width, 200)
        XCTAssertEqual(reduced.image.height, 100)
        XCTAssertEqual(reduced.interpolation, .none, "the copy already matches the screen, so no further smoothing")
        XCTAssertEqual(pixel(reduced.image, x: 100, y: 50), [255, 255, 255, 255])
        XCTAssertTrue(
            model.screenImage(devicePixelsPerImagePixel: CGSize(width: 0.5, height: 0.5)).image === reduced.image,
            "the copy is made once per size"
        )

        XCTAssertEqual(model.screenImage(devicePixelsPerImagePixel: CGSize(width: 1.5, height: 1.5)).interpolation, .high)
    }

    @MainActor
    func testUnsavedChangesTracking() {
        let model = AnnotationEditorModel(image: makeImage(), scale: 1)
        XCTAssertFalse(model.hasUnsavedChanges)
        model.tool = .rectangle
        model.dragChanged(start: CGPoint(x: 10, y: 10), current: CGPoint(x: 50, y: 50))
        model.dragEnded(at: CGPoint(x: 50, y: 50))
        XCTAssertTrue(model.hasUnsavedChanges)
        model.markSaved()
        XCTAssertFalse(model.hasUnsavedChanges)
        model.undo()
        XCTAssertTrue(model.hasUnsavedChanges)
    }

    @MainActor
    func testTypingTextOnTheCanvas() {
        let model = AnnotationEditorModel(image: makeImage(), scale: 1)
        model.choose(.text)
        click(model, at: CGPoint(x: 20, y: 30))
        XCTAssertEqual(model.textEdit?.origin, CGPoint(x: 20, y: 30))
        XCTAssertTrue(model.document.annotations.isEmpty, "nothing is added until typing ends")

        model.textEdit?.text = "Hello"
        click(model, at: CGPoint(x: 150, y: 80)) // clicking elsewhere ends typing, without starting a new text
        XCTAssertNil(model.textEdit)
        XCTAssertEqual(model.document.annotations.map(\.shape), [.text("Hello", at: CGPoint(x: 20, y: 30))])

        // Clicking the text again edits it; emptying it deletes it.
        click(model, at: CGPoint(x: 25, y: 35))
        XCTAssertEqual(model.textEdit?.text, "Hello")
        XCTAssertTrue(model.visibleAnnotations.isEmpty, "the edited text is hidden behind the field")
        model.textEdit?.text = "  "
        model.escape()
        XCTAssertTrue(model.document.annotations.isEmpty)

        model.undo()
        XCTAssertEqual(model.document.annotations.count, 1)
    }

    @MainActor
    func testEmptyNewTextAddsNothing() {
        let model = AnnotationEditorModel(image: makeImage(), scale: 1)
        model.choose(.text)
        click(model, at: CGPoint(x: 20, y: 30))
        model.commitTextEdit()
        XCTAssertTrue(model.document.annotations.isEmpty)
        XCTAssertFalse(model.canUndo)
    }

    @MainActor
    func testResizeSelectionWithHandle() {
        let model = AnnotationEditorModel(image: makeImage(), scale: 1)
        model.tool = .rectangle
        model.dragChanged(start: CGPoint(x: 10, y: 10), current: CGPoint(x: 50, y: 50))
        model.dragEnded(at: CGPoint(x: 50, y: 50))

        model.choose(.select)
        click(model, at: CGPoint(x: 30, y: 30))
        XCTAssertEqual(model.selectionHandles.count, 8)

        model.dragChanged(start: CGPoint(x: 50, y: 50), current: CGPoint(x: 70, y: 60))
        model.dragEnded(at: CGPoint(x: 70, y: 60))
        XCTAssertEqual(model.document.annotations.first?.shape, .rectangle(CGRect(x: 10, y: 10, width: 60, height: 50)))
    }

    @MainActor
    private func click(_ model: AnnotationEditorModel, at point: CGPoint) {
        model.dragChanged(start: point, current: point)
        model.dragEnded(at: point)
    }

    func testSpotlightDimsOutsideOnly() throws {
        let spot = Annotation(shape: .spotlight(CGRect(x: 50, y: 20, width: 100, height: 60)), style: AnnotationStyle())
        let result = try XCTUnwrap(AnnotationRenderer.flatten(baseImage: makeImage(), annotations: [spot]))
        XCTAssertGreaterThan(pixel(result, x: 100, y: 50)[0], 250, "inside stays bright")
        XCTAssertLessThan(pixel(result, x: 10, y: 10)[0], 150, "outside is dimmed")
    }

    func testEveryArrowStyleDrawsItsShaft() throws {
        for arrowStyle in ArrowStyle.allCases {
            let style = AnnotationStyle(color: RGBAColor(red: 1, green: 0, blue: 0), lineWidth: 6, arrowStyle: arrowStyle)
            let arrow = Annotation(shape: .arrow(from: CGPoint(x: 10, y: 50), to: CGPoint(x: 190, y: 50)), style: style)
            let result = try XCTUnwrap(AnnotationRenderer.flatten(baseImage: makeImage(), annotations: [arrow]))
            XCTAssertLessThan(pixel(result, x: 100, y: 50)[1], 80, "\(arrowStyle) should draw through the middle")
            XCTAssertGreaterThan(pixel(result, x: 100, y: 10)[1], 200, "\(arrowStyle) should stay on its line")
        }
    }

    @MainActor
    func testFilledRectangleToolFillsAndSpotlightToolAddsSpotlight() {
        let model = AnnotationEditorModel(image: makeImage(), scale: 1)
        model.choose(.filledRectangle)
        model.dragChanged(start: CGPoint(x: 10, y: 10), current: CGPoint(x: 40, y: 40))
        model.dragEnded(at: CGPoint(x: 40, y: 40))
        XCTAssertEqual(model.document.annotations.last?.style.isFilled, true)
        XCTAssertFalse(model.style.isFilled, "the tool doesn't change the shared style")

        model.choose(.spotlight)
        model.dragChanged(start: CGPoint(x: 50, y: 10), current: CGPoint(x: 90, y: 40))
        model.dragEnded(at: CGPoint(x: 90, y: 40))
        XCTAssertEqual(model.document.annotations.last?.shape, .spotlight(CGRect(x: 50, y: 10, width: 40, height: 30)))
    }

    func testBackgroundFramesTheScreenshot() throws {
        var settings = BackgroundSettings()
        settings.fill = .color(RGBAColor(red: 0, green: 0, blue: 1))
        settings.padding = 20
        settings.shadow = 0
        settings.cornerRadius = 0
        let composition = Composition(
            baseImage: makeImage(),
            annotations: [],
            region: CGRect(x: 0, y: 0, width: 200, height: 100),
            background: settings,
            scale: 1
        )
        let result = try XCTUnwrap(AnnotationRenderer.flatten(composition))
        XCTAssertEqual(result.width, 240)
        XCTAssertEqual(result.height, 140)
        XCTAssertGreaterThan(pixel(result, x: 5, y: 5)[2], 200, "padding shows the fill")
        XCTAssertLessThan(pixel(result, x: 5, y: 5)[0], 50)
        XCTAssertGreaterThan(pixel(result, x: 120, y: 70)[0], 250, "the screenshot sits in the middle")
        XCTAssertEqual(composition.imagePoint(fromOutput: CGPoint(x: 20, y: 20)), .zero)
    }

    func testContentBoundsFindsWhatDiffersFromTheEdge() {
        let context = CGContext(
            data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 10, y: 60, width: 30, height: 20)) // CG origin is bottom-left: y 20...40 from the top
        let image = context.makeImage()!
        let region = CGRect(x: 0, y: 0, width: 100, height: 100)

        let edge = ImageAnalysis.edgeColor(of: image, region: region)
        XCTAssertGreaterThan(edge.red, 0.95)
        XCTAssertEqual(ImageAnalysis.contentBounds(of: image, region: region, background: edge), CGRect(x: 10, y: 20, width: 30, height: 20))
    }

    @MainActor
    func testBackgroundPanelAndSlidersAreUndoable() {
        var library = BackgroundLibrary()
        library.lastUsed.padding = 33
        let model = AnnotationEditorModel(image: makeImage(), scale: 1, backgroundLibrary: library)
        var reported: BackgroundLibrary?
        model.onLibraryChanged = { reported = $0 }

        model.setBackgroundPanelShown(true)
        XCTAssertEqual(model.document.background?.padding, 33, "opening the panel starts from the last-used background")

        var settings = model.editableBackground
        for padding in [40.0, 50, 60] {
            settings.padding = padding
            model.previewBackground(settings)
        }
        XCTAssertEqual(model.document.background?.padding, 33, "previews don't touch the document")
        XCTAssertEqual(model.outputSize, CGSize(width: 320, height: 220))
        model.commitBackgroundPreview()
        XCTAssertEqual(model.document.background?.padding, 60)
        XCTAssertEqual(reported?.lastUsed.padding, 60)

        model.undo()
        XCTAssertEqual(model.document.background?.padding, 33, "a whole slider drag is one undo step")

        model.setBackground(nil)
        XCTAssertEqual(model.renderedImage()?.width, 200)
    }

    @MainActor
    func testDrawingWithABackgroundMapsToImagePixels() {
        let model = AnnotationEditorModel(image: makeImage(), scale: 1)
        var settings = BackgroundSettings()
        settings.padding = 50
        model.setBackground(settings)
        let composition = model.composition(annotations: [])
        // A drag at output (60, 60) is image (10, 10).
        model.tool = .rectangle
        let start = composition.imagePoint(fromOutput: CGPoint(x: 60, y: 60))
        let end = composition.imagePoint(fromOutput: CGPoint(x: 90, y: 80))
        model.dragChanged(start: start, current: end)
        model.dragEnded(at: end)
        XCTAssertEqual(model.document.annotations.first?.shape, .rectangle(CGRect(x: 10, y: 10, width: 30, height: 20)))
    }

    @MainActor
    func testAddedImageSitsBesideTheScreenshotAndExports() throws {
        let model = AnnotationEditorModel(image: makeImage(), scale: 1)
        // A 50 × 40 red PNG.
        let context = CGContext(
            data: nil, width: 50, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 50, height: 40))
        let png = try ImageWriter.data(for: context.makeImage()!, format: .png)

        XCTAssertTrue(model.addImage(data: png))
        XCTAssertFalse(model.addImage(data: Data([0, 1, 2])), "not an image")
        XCTAssertEqual(model.document.canvasSize, CGSize(width: 250, height: 100))
        XCTAssertEqual(model.tool, .select)
        XCTAssertNotNil(model.selectionBounds)

        let result = try XCTUnwrap(model.renderedImage())
        XCTAssertEqual(result.width, 250)
        XCTAssertLessThan(pixel(result, x: 220, y: 20)[1], 50, "the added picture is drawn")
        XCTAssertGreaterThan(pixel(result, x: 100, y: 50)[1], 200, "the screenshot is still there")

        model.undo()
        XCTAssertEqual(model.document.canvasSize, CGSize(width: 200, height: 100))
    }

    @MainActor
    func testEditorCommitsDraggedShapeAndUndoes() {
        let model = AnnotationEditorModel(image: makeImage(), scale: 1)
        model.tool = .rectangle
        model.dragChanged(start: CGPoint(x: 10, y: 10), current: CGPoint(x: 40, y: 30))
        model.dragChanged(start: CGPoint(x: 10, y: 10), current: CGPoint(x: 60, y: 50))
        model.dragEnded(at: CGPoint(x: 60, y: 50))
        XCTAssertEqual(model.document.annotations.count, 1)
        XCTAssertEqual(model.document.annotations.first?.shape, .rectangle(CGRect(x: 10, y: 10, width: 50, height: 40)))

        model.undo()
        XCTAssertTrue(model.document.annotations.isEmpty)
    }

    @MainActor
    func testCountersNumberThemselves() {
        let model = AnnotationEditorModel(image: makeImage(), scale: 1)
        model.tool = .counter
        for x in [10, 50] {
            let point = CGPoint(x: x, y: 10)
            model.dragChanged(start: point, current: point)
            model.dragEnded(at: point)
        }
        XCTAssertEqual(model.document.nextCounterNumber, 3)
    }

    @MainActor
    func testSelectAndMove() {
        let model = AnnotationEditorModel(image: makeImage(), scale: 1)
        model.tool = .rectangle
        model.dragChanged(start: CGPoint(x: 10, y: 10), current: CGPoint(x: 50, y: 50))
        model.dragEnded(at: CGPoint(x: 50, y: 50))

        model.tool = .select
        model.dragChanged(start: CGPoint(x: 30, y: 30), current: CGPoint(x: 40, y: 35))
        model.dragEnded(at: CGPoint(x: 40, y: 35))
        XCTAssertEqual(model.document.annotations.first?.shape, .rectangle(CGRect(x: 20, y: 15, width: 40, height: 40)))

        model.deleteSelection()
        XCTAssertTrue(model.document.annotations.isEmpty)
    }

    @MainActor
    func testPerToolSettingsRememberedAcrossToolsAndSessions() {
        var persisted = AnnotationPreferences()
        let first = AnnotationEditorModel(image: makeImage(), scale: 2, annotationPreferences: persisted)
        first.onAnnotationPreferencesChanged = { persisted = $0 }

        // Customize arrow settings at 2x scale.
        first.choose(.arrow)
        first.style.color = .blue
        first.style.lineWidth = 16 // 8 pt at 2x
        first.style.arrowStyle = .open
        first.applyStyleToSelection()

        // Switch to text and customize text settings.
        first.choose(.text)
        XCTAssertEqual(first.style.color, .red)
        XCTAssertEqual(first.style.fontSize, 36) // default 18 pt at 2x
        first.style.color = .green
        first.style.fontSize = 64 // 32 pt at 2x
        first.applyStyleToSelection()

        // Switching back to arrow restores arrow's settings.
        first.choose(.arrow)
        XCTAssertEqual(first.style.color, .blue)
        XCTAssertEqual(first.style.lineWidth, 16)
        XCTAssertEqual(first.style.arrowStyle, .open)

        // New session at 1x scale restores point-equivalent settings per tool.
        let second = AnnotationEditorModel(image: makeImage(), scale: 1, annotationPreferences: persisted)
        second.choose(.arrow)
        XCTAssertEqual(second.style.color, .blue)
        XCTAssertEqual(second.style.lineWidth, 8)
        XCTAssertEqual(second.style.arrowStyle, .open)

        second.choose(.text)
        XCTAssertEqual(second.style.color, .green)
        XCTAssertEqual(second.style.fontSize, 32)
    }

    @MainActor
    func testClickingExistingTextNearWideEdgeAndWithOverlapOrJitter() {
        let model = AnnotationEditorModel(image: makeImage(width: 600, height: 200), scale: 1)
        model.canvasAvailableSize = CGSize(width: 600, height: 200)

        // Add wide text and an overlapping highlight over it.
        model.choose(.text)
        click(model, at: CGPoint(x: 20, y: 40))
        model.textEdit?.text = "WWWWWWWW"
        model.commitTextEdit()

        let textAnnotation = model.document.annotations[0]
        let measuredBounds = model.bounds(of: textAnnotation)
        XCTAssertGreaterThan(measuredBounds.width, textAnnotation.bounds.width, "measured bold width exceeds rough 0.6*fontSize estimate for wide letters")

        model.choose(.highlight)
        model.dragChanged(start: CGPoint(x: 10, y: 30), current: CGPoint(x: 250, y: 90))
        model.dragEnded(at: CGPoint(x: 250, y: 90))

        // Clicking near the right edge of the wide text with .text tool edits it despite the overlapping highlight.
        model.choose(.text)
        click(model, at: CGPoint(x: measuredBounds.maxX - 2, y: measuredBounds.midY))
        XCTAssertEqual(model.textEdit?.id, textAnnotation.id)
        XCTAssertEqual(model.textEdit?.text, "WWWWWWWW")
        model.textEdit?.text = "Updated"
        model.commitTextEdit()
        XCTAssertEqual(model.document.annotations.first?.shape, .text("Updated", at: CGPoint(x: 20, y: 40)))

        // Clicking a second text box while editing the first commits the first and opens the second.
        click(model, at: CGPoint(x: 350, y: 40))
        model.textEdit?.text = "Second"
        model.commitTextEdit()
        let secondAnnotation = model.document.annotations.last!

        click(model, at: CGPoint(x: 30, y: 50))
        XCTAssertEqual(model.textEdit?.id, textAnnotation.id)
        model.textEdit?.text = "FirstEdited"
        click(model, at: CGPoint(x: 360, y: 50))
        XCTAssertEqual(model.textEdit?.id, secondAnnotation.id)
        XCTAssertEqual(model.document.annotations.first?.shape, .text("FirstEdited", at: CGPoint(x: 20, y: 40)))
        model.commitTextEdit()

        // In .select tool, clicking an already-selected text box with 1px jitter opens it for editing instead of moving it.
        model.choose(.select)
        click(model, at: CGPoint(x: 360, y: 50))
        XCTAssertEqual(model.selectedID, secondAnnotation.id)
        model.dragChanged(start: CGPoint(x: 360, y: 50), current: CGPoint(x: 361, y: 50))
        model.dragEnded(at: CGPoint(x: 361, y: 50))
        XCTAssertEqual(model.textEdit?.id, secondAnnotation.id)
        model.commitTextEdit()
    }

    @MainActor
    func testColorInspectorSamplesImageAndAnnotations() {
        let context = CGContext(
            data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 50, width: 100, height: 50)) // top half in top-left origin
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 100, height: 50)) // bottom half in top-left origin
        let image = context.makeImage()!

        let model = AnnotationEditorModel(image: image, scale: 1)

        // Add a green filled rectangle over part of the top half.
        model.choose(.filledRectangle)
        model.style.color = RGBAColor(red: 0, green: 1, blue: 0)
        model.dragChanged(start: CGPoint(x: 50, y: 10), current: CGPoint(x: 80, y: 40))
        model.dragEnded(at: CGPoint(x: 80, y: 40))

        model.choose(.colorInspector)
        let redSample = model.inspectColor(atOutputPoint: CGPoint(x: 10, y: 10))
        XCTAssertEqual(redSample?.color.hexString, "#FF0000")
        XCTAssertEqual(redSample?.gridSize, 11)
        XCTAssertEqual(redSample?.samples.count, 121)

        let greenSample = model.inspectColor(atOutputPoint: CGPoint(x: 65, y: 25))
        XCTAssertEqual(greenSample?.color.hexString, "#00FF00")

        model.setColorInspectorFormat(.rgb)
        let picked = model.pickColor(atOutputPoint: CGPoint(x: 10, y: 75))
        XCTAssertEqual(picked, "rgb(0, 0, 255)")
        XCTAssertEqual(model.pickedColor?.hexString, "#0000FF")

        // Esc returns to the previous tool.
        model.escape()
        XCTAssertEqual(model.tool, .filledRectangle)
    }

    func testAutoGrowingTextViewMeasuresUnwrappedGrowth() {
        let font = NSFont.systemFont(ofSize: 18, weight: .bold)
        let shortSize = AutoGrowingTextView.measuredSize(text: "Hi", placeholder: "Type here", font: font)
        let longSize = AutoGrowingTextView.measuredSize(text: "Hello, this is a long single line of text!", placeholder: "Type here", font: font)
        XCTAssertGreaterThan(longSize.width, shortSize.width)
        XCTAssertEqual(longSize.height, shortSize.height)

        let twoLineSize = AutoGrowingTextView.measuredSize(text: "Line 1\nLine 2", placeholder: "Type here", font: font)
        XCTAssertGreaterThan(twoLineSize.height, shortSize.height)
    }
}
