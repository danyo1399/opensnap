import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
@testable import OpenSnapCore

final class ZoomLevelTests: XCTestCase {
    func testFitNeverEnlarges() {
        XCTAssertEqual(ZoomLevel.fitScale(content: CGSize(width: 100, height: 100), available: CGSize(width: 800, height: 600)), 1)
        XCTAssertEqual(ZoomLevel.fitScale(content: CGSize(width: 2000, height: 500), available: CGSize(width: 1000, height: 1000)), 0.5)
        XCTAssertEqual(ZoomLevel.fitScale(content: .zero, available: CGSize(width: 10, height: 10)), 1)
    }

    func testScaleResolvesFit() {
        XCTAssertEqual(ZoomLevel.fit.scale(fitScale: 0.68), 0.68)
        XCTAssertEqual(ZoomLevel.fixed(2).scale(fitScale: 0.68), 2)
    }

    func testStepping() {
        XCTAssertEqual(ZoomLevel.zoomedIn(from: 0.68), .fixed(0.75))
        XCTAssertEqual(ZoomLevel.zoomedIn(from: 1), .fixed(1.25))
        XCTAssertEqual(ZoomLevel.zoomedOut(from: 1), .fixed(0.75))
        XCTAssertEqual(ZoomLevel.zoomedOut(from: 0.1), .fixed(0.25))
        XCTAssertEqual(ZoomLevel.zoomedIn(from: 100), .fixed(8))
    }

    func testPercentLabel() {
        XCTAssertEqual(ZoomLevel.percentLabel(0.678), "68%")
        XCTAssertEqual(ZoomLevel.percentLabel(1), "100%")
    }

    func testImageFormatFromExtension() {
        XCTAssertEqual(ImageFormat(fileExtension: "JPEG"), .jpeg)
        XCTAssertEqual(ImageFormat(fileExtension: "jpg"), .jpeg)
        XCTAssertEqual(ImageFormat(fileExtension: "png"), .png)
        XCTAssertNil(ImageFormat(fileExtension: "gif"))
    }
}
