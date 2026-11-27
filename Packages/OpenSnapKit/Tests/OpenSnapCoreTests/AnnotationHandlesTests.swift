import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
@testable import OpenSnapCore

final class AnnotationHandlesTests: XCTestCase {
    private let style = AnnotationStyle(color: .red, lineWidth: 4)

    func testBoxShapesHaveEightHandlesOnTheirGeometry() {
        let rect = Annotation(shape: .rectangle(CGRect(x: 10, y: 20, width: 100, height: 50)), style: style)
        XCTAssertEqual(rect.handles.count, 8)
        XCTAssertEqual(rect.handle(at: CGPoint(x: 112, y: 71), tolerance: 5), .box(.bottomRight))
        XCTAssertEqual(rect.handle(at: CGPoint(x: 60, y: 19), tolerance: 5), .box(.top))
        XCTAssertNil(rect.handle(at: CGPoint(x: 60, y: 45), tolerance: 5))
    }

    func testTextAndCountersHaveNoHandles() {
        XCTAssertTrue(Annotation(shape: .text("Hi", at: .zero), style: style).handles.isEmpty)
        XCTAssertTrue(Annotation(shape: .counter(1, at: .zero), style: style).handles.isEmpty)
    }

    func testResizeRectangleCorner() {
        let rect = Annotation(shape: .ellipse(CGRect(x: 10, y: 20, width: 100, height: 50)), style: style)
        let resized = rect.resized(.box(.topLeft), by: CGSize(width: 5, height: -10))
        XCTAssertEqual(resized.shape, .ellipse(CGRect(x: 15, y: 10, width: 95, height: 60)))
        XCTAssertEqual(resized.id, rect.id)
    }

    func testResizePastOppositeEdgeFlips() {
        let rect = Annotation(shape: .pixelate(CGRect(x: 0, y: 0, width: 10, height: 10)), style: style)
        XCTAssertEqual(rect.resized(.box(.right), by: CGSize(width: -30, height: 0)).shape, .pixelate(CGRect(x: -20, y: 0, width: 20, height: 10)))
    }

    func testArrowEndpoints() {
        let arrow = Annotation(shape: .arrow(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 100, y: 0)), style: style)
        XCTAssertEqual(arrow.handle(at: CGPoint(x: 98, y: 2), tolerance: 5), .end)
        XCTAssertEqual(arrow.resized(.end, by: CGSize(width: 0, height: 50)).shape, .arrow(from: .zero, to: CGPoint(x: 100, y: 50)))
        XCTAssertEqual(arrow.resized(.start, by: CGSize(width: 10, height: 0)).shape, .arrow(from: CGPoint(x: 10, y: 0), to: CGPoint(x: 100, y: 0)))
    }

    func testFreehandScalesItsPoints() {
        let path = Annotation(shape: .freehand([CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 20)]), style: style)
        let resized = path.resized(.box(.bottomRight), by: CGSize(width: 10, height: 20))
        XCTAssertEqual(resized.shape, .freehand([CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 40)]))

        let flat = Annotation(shape: .freehand([CGPoint(x: 0, y: 5), CGPoint(x: 10, y: 5)]), style: style)
        XCTAssertEqual(
            flat.resized(.box(.bottom), by: CGSize(width: 0, height: 10)).shape,
            .freehand([CGPoint(x: 0, y: 5), CGPoint(x: 10, y: 5)]),
            "a flat path keeps its line instead of dividing by zero"
        )
    }
}
