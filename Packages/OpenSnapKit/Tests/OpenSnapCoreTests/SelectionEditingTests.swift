import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
@testable import OpenSnapCore

final class SelectionEditingTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)
    private let rect = CGRect(x: 100, y: 100, width: 400, height: 200)

    func testGlobalRectRoundTripsDisplayLocalRect() {
        let screen = CGRect(x: 1512, y: -200, width: 1920, height: 1080)
        let local = CGRect(x: 100, y: 50, width: 300, height: 200)
        let global = ScreenGeometry.globalRect(fromDisplayLocal: local, screenFrame: screen)
        XCTAssertEqual(global, CGRect(x: 1612, y: 630, width: 300, height: 200))
        XCTAssertEqual(ScreenGeometry.displayLocalRect(global, screenFrame: screen), local)
    }

    func testHandleHitTesting() {
        XCTAssertEqual(SelectionEditing.handle(at: CGPoint(x: 102, y: 98), in: rect), .topLeft)
        XCTAssertEqual(SelectionEditing.handle(at: CGPoint(x: 500, y: 300), in: rect), .bottomRight)
        XCTAssertEqual(SelectionEditing.handle(at: CGPoint(x: 300, y: 104), in: rect), .top)
        XCTAssertEqual(SelectionEditing.handle(at: CGPoint(x: 497, y: 200), in: rect), .right)
        XCTAssertNil(SelectionEditing.handle(at: CGPoint(x: 300, y: 200), in: rect))
        XCTAssertNil(SelectionEditing.handle(at: CGPoint(x: 50, y: 50), in: rect))
    }

    func testHandlePoints() {
        XCTAssertEqual(SelectionEditing.point(of: .topLeft, in: rect), CGPoint(x: 100, y: 100))
        XCTAssertEqual(SelectionEditing.point(of: .bottom, in: rect), CGPoint(x: 300, y: 300))
        XCTAssertEqual(SelectionEditing.point(of: .right, in: rect), CGPoint(x: 500, y: 200))
    }

    func testResizeFromCornerKeepsOppositeCorner() {
        let result = SelectionEditing.resize(rect, handle: .topLeft, to: CGPoint(x: 50, y: 60), within: bounds)
        XCTAssertEqual(result, CGRect(x: 50, y: 60, width: 450, height: 240))
    }

    func testResizeFromEdgeChangesOneAxis() {
        let result = SelectionEditing.resize(rect, handle: .right, to: CGPoint(x: 700, y: 999), within: bounds)
        XCTAssertEqual(result, CGRect(x: 100, y: 100, width: 600, height: 200))
    }

    func testResizeIsClampedToBoundsAndMinimumSize() {
        let outside = SelectionEditing.resize(rect, handle: .bottomRight, to: CGPoint(x: 5000, y: 5000), within: bounds)
        XCTAssertEqual(outside, CGRect(x: 100, y: 100, width: 900, height: 700))

        let crossed = SelectionEditing.resize(rect, handle: .left, to: CGPoint(x: 900, y: 200), within: bounds)
        XCTAssertEqual(crossed.maxX, 500)
        XCTAssertEqual(crossed.width, SelectionEditing.minimumSize.width)
    }

    func testResizeWithAspectRatio() {
        let corner = SelectionEditing.resize(
            rect, handle: .bottomRight, to: CGPoint(x: 900, y: 320), within: bounds, aspectRatio: 2
        )
        XCTAssertEqual(corner, CGRect(x: 100, y: 100, width: 440, height: 220))

        // Limited by the room below the fixed top-left corner.
        let limited = SelectionEditing.resize(
            rect, handle: .bottomRight, to: CGPoint(x: 1000, y: 800), within: bounds, aspectRatio: 1
        )
        XCTAssertEqual(limited, CGRect(x: 100, y: 100, width: 700, height: 700))

        let edge = SelectionEditing.resize(
            rect, handle: .right, to: CGPoint(x: 700, y: 0), within: bounds, aspectRatio: 2
        )
        XCTAssertEqual(edge, CGRect(x: 100, y: 50, width: 600, height: 300))
    }

    func testMoveSlidesAlongBounds() {
        XCTAssertEqual(
            SelectionEditing.move(rect, dx: 10, dy: -20, within: bounds),
            CGRect(x: 110, y: 80, width: 400, height: 200)
        )
        XCTAssertEqual(
            SelectionEditing.move(rect, dx: 5000, dy: -5000, within: bounds),
            CGRect(x: 600, y: 0, width: 400, height: 200)
        )
    }

    func testResizedToSizeKeepsCentreAndFits() {
        XCTAssertEqual(
            SelectionEditing.resized(rect, to: CGSize(width: 200, height: 100), within: bounds),
            CGRect(x: 200, y: 150, width: 200, height: 100)
        )
        XCTAssertEqual(
            SelectionEditing.resized(rect, to: CGSize(width: 1920, height: 1080), within: bounds),
            bounds
        )
    }

    func testApplyingAspectRatio() {
        let square = SelectionEditing.applyingAspectRatio(1, to: rect, within: bounds)
        XCTAssertEqual(square.width, 400)
        XCTAssertEqual(square.height, 400)
        XCTAssertEqual(square.midX, rect.midX)

        let tall = SelectionEditing.applyingAspectRatio(9.0 / 16.0, to: rect, within: bounds)
        XCTAssertEqual(tall.height, 711.11, accuracy: 0.01)
        XCTAssertTrue(bounds.contains(tall))
    }

    func testPanelInsideLargeSelection() {
        let frame = SelectionEditing.panelFrame(
            size: CGSize(width: 200, height: 100), for: CGRect(x: 100, y: 100, width: 600, height: 400),
            within: bounds, placement: .insideIfRoom
        )
        XCTAssertEqual(frame, CGRect(x: 300, y: 250, width: 200, height: 100))
    }

    func testPanelBelowSmallSelectionThenAbove() {
        let small = CGRect(x: 400, y: 100, width: 100, height: 50)
        let below = SelectionEditing.panelFrame(
            size: CGSize(width: 200, height: 100), for: small, within: bounds, placement: .insideIfRoom
        )
        XCTAssertEqual(below.minY, 162)
        XCTAssertEqual(below.midX, small.midX)

        let nearBottom = CGRect(x: 400, y: 700, width: 100, height: 50)
        let above = SelectionEditing.panelFrame(
            size: CGSize(width: 200, height: 100), for: nearBottom, within: bounds, placement: .outside
        )
        XCTAssertEqual(above.maxY, 688)
    }

    func testOutsidePanelFallsBackInsideForFullScreenSelection() {
        let frame = SelectionEditing.panelFrame(
            size: CGSize(width: 200, height: 40), for: bounds, within: bounds, placement: .outside
        )
        XCTAssertEqual(frame, CGRect(x: 400, y: 748, width: 200, height: 40))
    }

    func testPanelIsKeptOnScreenHorizontally() {
        let frame = SelectionEditing.panelFrame(
            size: CGSize(width: 200, height: 40), for: CGRect(x: 0, y: 100, width: 20, height: 20),
            within: bounds, placement: .outside
        )
        XCTAssertEqual(frame.minX, 8)
    }
}

final class PauseTimelineTests: XCTestCase {
    func testTimesShiftByEarlierPauses() {
        var timeline = PauseTimeline()
        XCTAssertEqual(timeline.adjustedTime(5), 5)

        timeline.pause(at: 10)
        XCTAssertTrue(timeline.isPaused)
        XCTAssertNil(timeline.adjustedTime(12))
        XCTAssertEqual(timeline.adjustedTime(9), 9)

        timeline.resume(at: 14)
        XCTAssertFalse(timeline.isPaused)
        XCTAssertNil(timeline.adjustedTime(12), "Late samples from inside a pause are dropped")
        XCTAssertEqual(timeline.adjustedTime(15), 11)

        timeline.pause(at: 20)
        timeline.resume(at: 21)
        XCTAssertEqual(timeline.adjustedTime(30), 25)
    }

    func testRepeatedPauseOrResumeIsIgnored() {
        var timeline = PauseTimeline()
        timeline.resume(at: 3)
        timeline.pause(at: 10)
        timeline.pause(at: 12)
        timeline.resume(at: 15)
        timeline.resume(at: 18)
        XCTAssertEqual(timeline.pausedDuration(at: 30), 5)
    }

    func testElapsedExcludesPauses() {
        var timeline = PauseTimeline()
        timeline.pause(at: 105)
        XCTAssertEqual(timeline.elapsed(since: 100, at: 108), 5)
        timeline.resume(at: 110)
        XCTAssertEqual(timeline.elapsed(since: 100, at: 120), 15)
    }

    func testFormatting() {
        XCTAssertEqual(PauseTimeline.formatted(9.7), "0:09")
        XCTAssertEqual(PauseTimeline.formatted(125), "2:05")
        XCTAssertEqual(PauseTimeline.formatted(3725), "1:02:05")
        XCTAssertEqual(PauseTimeline.formatted(-3), "0:00")
    }
}
