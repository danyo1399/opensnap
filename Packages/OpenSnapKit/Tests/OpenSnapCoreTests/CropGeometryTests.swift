import Foundation
#if canImport(CoreGraphics)
import CoreGraphics // CGRect/CGPoint conformances & helpers on Darwin (Foundation provides them on Linux)
#endif
import XCTest
@testable import OpenSnapCore

final class CropGeometryTests: XCTestCase {
    private let rect = CGRect(x: 100, y: 100, width: 200, height: 100)
    private let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)

    func testHandleHitTesting() {
        XCTAssertEqual(CropGeometry.handle(at: CGPoint(x: 98, y: 103), in: rect, tolerance: 5), .topLeft)
        XCTAssertEqual(CropGeometry.handle(at: CGPoint(x: 300, y: 200), in: rect, tolerance: 5), .bottomRight)
        XCTAssertEqual(CropGeometry.handle(at: CGPoint(x: 200, y: 96), in: rect, tolerance: 5), .top)
        XCTAssertEqual(CropGeometry.handle(at: CGPoint(x: 303, y: 150), in: rect, tolerance: 5), .right)
        XCTAssertEqual(CropGeometry.handle(at: CGPoint(x: 200, y: 150), in: rect, tolerance: 5), .interior)
        XCTAssertNil(CropGeometry.handle(at: CGPoint(x: 50, y: 150), in: rect, tolerance: 5))
        XCTAssertNil(CropGeometry.handle(at: CGPoint(x: 200, y: 210), in: rect, tolerance: 5))
    }

    func testHandleOnTinyRectPicksTheCloserEdge() {
        let tiny = CGRect(x: 10, y: 10, width: 4, height: 40)
        XCTAssertEqual(CropGeometry.handle(at: CGPoint(x: 11, y: 30), in: tiny, tolerance: 5), .left)
        XCTAssertEqual(CropGeometry.handle(at: CGPoint(x: 13, y: 30), in: tiny, tolerance: 5), .right)
    }

    func testHandlePositions() {
        XCTAssertEqual(CropHandle.topLeft.position(in: rect), CGPoint(x: 100, y: 100))
        XCTAssertEqual(CropHandle.bottom.position(in: rect), CGPoint(x: 200, y: 200))
        XCTAssertNil(CropHandle.interior.position(in: rect))
        XCTAssertEqual(CropHandle.allCases.compactMap { $0.position(in: rect) }.count, 8)
    }

    func testDraggingCornersAndEdges() {
        XCTAssertEqual(
            CropGeometry.adjust(rect, handle: .topLeft, by: CGSize(width: -20, height: 10), within: bounds),
            CGRect(x: 80, y: 110, width: 220, height: 90)
        )
        XCTAssertEqual(
            CropGeometry.adjust(rect, handle: .right, by: CGSize(width: 30, height: 999), within: bounds),
            CGRect(x: 100, y: 100, width: 230, height: 100),
            "an edge handle only moves its own edge"
        )
    }

    func testEdgesStayInsideBoundsAndDoNotFlip() {
        XCTAssertEqual(
            CropGeometry.adjust(rect, handle: .bottomRight, by: CGSize(width: 500, height: 500), within: bounds),
            CGRect(x: 100, y: 100, width: 300, height: 200)
        )
        XCTAssertEqual(
            CropGeometry.adjust(rect, handle: .left, by: CGSize(width: 500, height: 0), within: bounds, minimumSize: 4),
            CGRect(x: 296, y: 100, width: 4, height: 100)
        )
    }

    func testMovingKeepsSizeAndSlidesAlongBounds() {
        XCTAssertEqual(
            CropGeometry.adjust(rect, handle: .interior, by: CGSize(width: 10, height: -20), within: bounds),
            CGRect(x: 110, y: 80, width: 200, height: 100)
        )
        XCTAssertEqual(
            CropGeometry.adjust(rect, handle: .interior, by: CGSize(width: -500, height: 500), within: bounds),
            CGRect(x: 0, y: 200, width: 200, height: 100)
        )
    }

    func testNormalizedClipsAndSnaps() {
        XCTAssertEqual(
            CropGeometry.normalized(CGRect(x: 350.6, y: -10, width: 100, height: 20.2), within: bounds),
            CGRect(x: 351, y: 0, width: 49, height: 10)
        )
        XCTAssertEqual(
            CropGeometry.normalized(CGRect(x: 20, y: 20, width: -10, height: -10), within: bounds),
            CGRect(x: 10, y: 10, width: 10, height: 10),
            "negative sizes are standardized"
        )
        XCTAssertNil(CropGeometry.normalized(CGRect(x: 500, y: 0, width: 10, height: 10), within: bounds))
        XCTAssertNil(CropGeometry.normalized(CGRect(x: 10, y: 10, width: 0.3, height: 50), within: bounds))
    }
}
