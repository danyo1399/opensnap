import Foundation
#if canImport(CoreGraphics)
import CoreGraphics // CGRect/CGPoint conformances & helpers on Darwin (Foundation provides them on Linux)
#endif
import XCTest
@testable import OpenSnapCore

final class AnnotationDocumentTests: XCTestCase {
    private let style = AnnotationStyle(color: .red, lineWidth: 4)

    func testHitTestingPrefersTopmost() {
        var doc = AnnotationDocument(canvasSize: CGSize(width: 500, height: 500))
        let bottom = Annotation(shape: .rectangle(CGRect(x: 0, y: 0, width: 200, height: 200)), style: style)
        let top = Annotation(shape: .ellipse(CGRect(x: 50, y: 50, width: 50, height: 50)), style: style)
        doc.add(bottom)
        doc.add(top)

        XCTAssertEqual(doc.annotation(at: CGPoint(x: 60, y: 60))?.id, top.id)
        XCTAssertEqual(doc.annotation(at: CGPoint(x: 150, y: 150))?.id, bottom.id)
        XCTAssertNil(doc.annotation(at: CGPoint(x: 400, y: 400)))

        doc.bringToFront(id: bottom.id)
        XCTAssertEqual(doc.annotation(at: CGPoint(x: 60, y: 60))?.id, bottom.id)
    }

    func testCounterNumbersIncrement() {
        var doc = AnnotationDocument(canvasSize: CGSize(width: 10, height: 10))
        XCTAssertEqual(doc.nextCounterNumber, 1)
        doc.add(Annotation(shape: .counter(1, at: .zero), style: style))
        doc.add(Annotation(shape: .counter(4, at: .zero), style: style))
        XCTAssertEqual(doc.nextCounterNumber, 5)
    }

    func testTranslateMovesEveryPoint() {
        let arrow = Annotation(shape: .arrow(from: CGPoint(x: 1, y: 2), to: CGPoint(x: 3, y: 4)), style: style)
        let moved = arrow.translated(by: CGSize(width: 10, height: -1))
        XCTAssertEqual(moved.shape, .arrow(from: CGPoint(x: 11, y: 1), to: CGPoint(x: 13, y: 3)))
        XCTAssertEqual(moved.id, arrow.id)

        let path = Annotation(shape: .freehand([.zero, CGPoint(x: 5, y: 5)]), style: style)
        XCTAssertEqual(path.translated(by: CGSize(width: 1, height: 1)).shape, .freehand([CGPoint(x: 1, y: 1), CGPoint(x: 6, y: 6)]))
    }

    func testTinyShapesAreNotSignificant() {
        XCTAssertFalse(Annotation(shape: .rectangle(CGRect(x: 0, y: 0, width: 1, height: 1)), style: style).isSignificant)
        XCTAssertTrue(Annotation(shape: .rectangle(CGRect(x: 0, y: 0, width: 20, height: 1)), style: style).isSignificant)
        XCTAssertTrue(Annotation(shape: .counter(1, at: .zero), style: style).isSignificant)
        XCTAssertFalse(Annotation(shape: .freehand([.zero]), style: style).isSignificant)
    }

    func testDocumentCodableRoundTrip() throws {
        var doc = AnnotationDocument(canvasSize: CGSize(width: 800, height: 600))
        doc.add(Annotation(shape: .text("Hello", at: CGPoint(x: 10, y: 20)), style: style))
        doc.add(Annotation(shape: .pixelate(CGRect(x: 1, y: 2, width: 3, height: 4)), style: style))
        let data = try JSONEncoder().encode(doc)
        XCTAssertEqual(try JSONDecoder().decode(AnnotationDocument.self, from: data), doc)
    }

    func testStylesFromOlderDocumentsDecode() throws {
        let json = #"{"color":{"red":1,"green":0,"blue":0,"alpha":1},"lineWidth":3,"isFilled":true,"fontSize":20}"#
        let style = try JSONDecoder().decode(AnnotationStyle.self, from: Data(json.utf8))
        XCTAssertEqual(style.arrowStyle, .filled)
        XCTAssertEqual(style.lineWidth, 3)
        XCTAssertTrue(style.isFilled)

        var withArrow = style
        withArrow.arrowStyle = .double
        XCTAssertEqual(try JSONDecoder().decode(AnnotationStyle.self, from: JSONEncoder().encode(withArrow)), withArrow)
    }

    func testSpotlightMovesAndResizes() {
        let spot = Annotation(shape: .spotlight(CGRect(x: 0, y: 0, width: 10, height: 10)), style: style)
        XCTAssertEqual(spot.translated(by: CGSize(width: 5, height: 5)).shape, .spotlight(CGRect(x: 5, y: 5, width: 10, height: 10)))
        XCTAssertEqual(spot.resized(.box(.right), by: CGSize(width: 10, height: 0)).shape, .spotlight(CGRect(x: 0, y: 0, width: 20, height: 10)))
        XCTAssertEqual(spot.bounds, CGRect(x: 0, y: 0, width: 10, height: 10))
    }

    func testAppendImageGrowsTheCanvasAndCrop() throws {
        var doc = AnnotationDocument(canvasSize: CGSize(width: 100, height: 50))
        doc.setCrop(CGRect(x: 10, y: 10, width: 50, height: 30))
        let added = doc.appendImage(Data([1, 2, 3]), size: CGSize(width: 40, height: 80))
        guard case let .image(id, rect) = added.shape else { return XCTFail("expected an image") }
        XCTAssertEqual(rect, CGRect(x: 100, y: 0, width: 40, height: 80))
        XCTAssertEqual(doc.canvasSize, CGSize(width: 140, height: 80))
        XCTAssertEqual(doc.cropRect, CGRect(x: 10, y: 0, width: 130, height: 80))
        XCTAssertEqual(doc.images[id], Data([1, 2, 3]))

        XCTAssertEqual(try JSONDecoder().decode(AnnotationDocument.self, from: JSONEncoder().encode(doc)), doc)

        doc.remove(id: added.id)
        XCTAssertNil(doc.images[id], "deleting the layer drops its data")
    }

    func testImageCornersKeepProportions() {
        let image = Annotation(shape: .image(UUID(), CGRect(x: 0, y: 0, width: 100, height: 50)), style: style)
        guard case let .image(_, corner) = image.resized(.box(.bottomRight), by: CGSize(width: 100, height: 0)).shape,
              case let .image(_, edge) = image.resized(.box(.bottom), by: CGSize(width: 0, height: 50)).shape
        else { return XCTFail("expected images") }
        XCTAssertEqual(corner, CGRect(x: 0, y: 0, width: 200, height: 100))
        XCTAssertEqual(edge, CGRect(x: 0, y: 0, width: 100, height: 100))

        guard case let .image(_, topLeft) = image.resized(.box(.topLeft), by: CGSize(width: 50, height: 0)).shape else { return XCTFail() }
        XCTAssertEqual(topLeft, CGRect(x: 50, y: 25, width: 50, height: 25), "shrinking from top-left stays anchored bottom-right")
    }

    func testCropIsClippedSnappedAndClearedWhenFull() {
        var doc = AnnotationDocument(canvasSize: CGSize(width: 100, height: 80))
        XCTAssertNil(doc.cropRect)
        XCTAssertEqual(doc.visibleRect, CGRect(x: 0, y: 0, width: 100, height: 80))

        doc.setCrop(CGRect(x: 10.4, y: -20, width: 30.3, height: 50))
        XCTAssertEqual(doc.cropRect, CGRect(x: 10, y: 0, width: 31, height: 30))
        XCTAssertEqual(doc.visibleRect, doc.cropRect)

        doc.setCrop(CGRect(x: -5, y: -5, width: 200, height: 200))
        XCTAssertNil(doc.cropRect, "a crop covering the whole canvas is no crop")

        doc.setCrop(CGRect(x: 10, y: 10, width: 20, height: 20))
        doc.setCrop(CGRect(x: 500, y: 500, width: 10, height: 10))
        XCTAssertNil(doc.cropRect, "a crop outside the canvas clears it")
    }

    func testCropRoundTripsAndOlderDocumentsDecode() throws {
        var doc = AnnotationDocument(canvasSize: CGSize(width: 800, height: 600))
        doc.setCrop(CGRect(x: 10, y: 20, width: 300, height: 200))
        let data = try JSONEncoder().encode(doc)
        XCTAssertEqual(try JSONDecoder().decode(AnnotationDocument.self, from: data), doc)

        // Documents written before cropping existed have no `cropRect` key.
        let legacy = try JSONEncoder().encode(AnnotationDocument(canvasSize: CGSize(width: 8, height: 6)))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: legacy) as? [String: Any])
        object.removeValue(forKey: "cropRect")
        let decoded = try JSONDecoder().decode(AnnotationDocument.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(decoded.cropRect)
        XCTAssertEqual(decoded.canvasSize, CGSize(width: 8, height: 6))
    }

    func testCropIsUndoable() {
        var history = UndoHistory(AnnotationDocument(canvasSize: CGSize(width: 100, height: 100)))
        history.apply { $0.setCrop(CGRect(x: 0, y: 0, width: 50, height: 50)) }
        XCTAssertNotNil(history.current.cropRect)
        history.undo()
        XCTAssertNil(history.current.cropRect)
    }
}

final class UndoHistoryTests: XCTestCase {
    func testUndoRedo() {
        var history = UndoHistory([Int]())
        history.apply { $0.append(1) }
        history.apply { $0.append(2) }
        XCTAssertEqual(history.current, [1, 2])

        history.undo()
        XCTAssertEqual(history.current, [1])
        XCTAssertTrue(history.canRedo)

        history.redo()
        XCTAssertEqual(history.current, [1, 2])
        XCTAssertFalse(history.canRedo)
    }

    func testNoOpChangesAreNotRecorded() {
        var history = UndoHistory(0)
        history.apply { $0 = 0 }
        XCTAssertFalse(history.canUndo)
    }

    func testNewChangeClearsRedo() {
        var history = UndoHistory(0)
        history.apply { $0 = 1 }
        history.undo()
        history.apply { $0 = 2 }
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.current, 2)
    }

    func testLimit() {
        var history = UndoHistory(0, limit: 2)
        (1...5).forEach { value in history.apply { $0 = value } }
        history.undo()
        history.undo()
        history.undo()
        XCTAssertEqual(history.current, 3)
    }
}
