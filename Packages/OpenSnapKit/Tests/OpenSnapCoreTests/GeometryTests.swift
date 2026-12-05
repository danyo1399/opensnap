import Foundation
#if canImport(CoreGraphics)
import CoreGraphics // CGRect/CGPoint conformances & helpers on Darwin (Foundation provides them on Linux)
#endif
import XCTest
@testable import OpenSnapCore

final class ScreenGeometryTests: XCTestCase {
    func testRectFromPointsIsNormalized() {
        let rect = ScreenGeometry.rect(from: CGPoint(x: 50, y: 10), to: CGPoint(x: 10, y: 40))
        XCTAssertEqual(rect, CGRect(x: 10, y: 10, width: 40, height: 30))
    }

    func testFlipIsItsOwnInverse() {
        let rect = CGRect(x: 100, y: 200, width: 300, height: 150)
        let flipped = ScreenGeometry.flip(rect, primaryScreenHeight: 1000)
        XCTAssertEqual(flipped, CGRect(x: 100, y: 650, width: 300, height: 150))
        XCTAssertEqual(ScreenGeometry.flip(flipped, primaryScreenHeight: 1000), rect)
    }

    func testDisplayLocalRectOnSecondaryScreen() {
        // A 1920x1080 screen to the right of the primary, AppKit coordinates.
        let screen = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
        let selection = CGRect(x: 1612, y: 880, width: 200, height: 100) // near the top-left
        XCTAssertEqual(
            ScreenGeometry.displayLocalRect(selection, screenFrame: screen),
            CGRect(x: 100, y: 100, width: 200, height: 100)
        )
    }

    func testDisplayLocalRectIsClampedToScreen() {
        let screen = CGRect(x: 0, y: 0, width: 100, height: 100)
        let local = ScreenGeometry.displayLocalRect(CGRect(x: -10, y: 50, width: 40, height: 80), screenFrame: screen)
        XCTAssertEqual(local, CGRect(x: 0, y: 0, width: 30, height: 50))
        XCTAssertEqual(ScreenGeometry.displayLocalRect(CGRect(x: 500, y: 500, width: 1, height: 1), screenFrame: screen), .zero)
    }

    func testAspectFitSizeOnlyScalesDown() {
        let bounds = CGSize(width: 800, height: 600)
        XCTAssertEqual(ScreenGeometry.aspectFitSize(CGSize(width: 400, height: 300), within: bounds), CGSize(width: 400, height: 300))
        XCTAssertEqual(ScreenGeometry.aspectFitSize(CGSize(width: 1600, height: 600), within: bounds), CGSize(width: 800, height: 300))
        XCTAssertEqual(ScreenGeometry.aspectFitSize(CGSize(width: 300, height: 1200), within: bounds), CGSize(width: 150, height: 600))
        XCTAssertEqual(ScreenGeometry.aspectFitSize(.zero, within: bounds), .zero)
    }

    func testPinnedWindowFrameStaysWhereTheAreaWasCaptured() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let area = CGRect(x: 100, y: 200, width: 300, height: 150)
        let frame = ScreenGeometry.pinnedWindowFrame(imagePointSize: area.size, anchor: area, visibleFrame: visible)
        XCTAssertEqual(frame, area)
    }

    func testPinnedWindowFrameIsCenteredWithoutAnchor() {
        let visible = CGRect(x: 0, y: 25, width: 1000, height: 800)
        let frame = ScreenGeometry.pinnedWindowFrame(imagePointSize: CGSize(width: 200, height: 100), anchor: nil, visibleFrame: visible)
        XCTAssertEqual(frame, CGRect(x: 400, y: 375, width: 200, height: 100))
    }

    func testPinnedWindowFrameShrinksAndStaysOnScreen() {
        // A full-display capture on a secondary screen is shrunk to 80% and kept inside it.
        let visible = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let frame = ScreenGeometry.pinnedWindowFrame(
            imagePointSize: CGSize(width: 1920, height: 1080),
            anchor: CGRect(x: 1440, y: 0, width: 1920, height: 1080),
            visibleFrame: visible
        )
        XCTAssertEqual(frame.size, CGSize(width: 1536, height: 864))
        XCTAssertTrue(visible.contains(frame))

        // An anchor hanging off the edge is pulled back inside.
        let edge = ScreenGeometry.pinnedWindowFrame(
            imagePointSize: CGSize(width: 200, height: 100),
            anchor: CGRect(x: 3300, y: 1050, width: 200, height: 100),
            visibleFrame: visible
        )
        XCTAssertEqual(edge, CGRect(x: 3160, y: 980, width: 200, height: 100))
    }

    func testCanvasPointToImagePixels() {
        let viewport = CGRect(x: 100, y: 50, width: 400, height: 300)
        XCTAssertEqual(ScreenGeometry.imagePoint(fromCanvas: .zero, viewport: viewport, pointsPerPixel: 0.5), CGPoint(x: 100, y: 50))
        XCTAssertEqual(
            ScreenGeometry.imagePoint(fromCanvas: CGPoint(x: 20, y: 10), viewport: viewport, pointsPerPixel: 0.5),
            CGPoint(x: 140, y: 70)
        )
        XCTAssertEqual(
            ScreenGeometry.imagePoint(fromCanvas: CGPoint(x: 3, y: 4), viewport: viewport, pointsPerPixel: 0),
            CGPoint(x: 103, y: 54),
            "a zero scale must not divide by zero"
        )
    }

    func testCanvasPointToImagePixelsPerAxis() {
        let point = ScreenGeometry.imagePoint(
            fromCanvas: CGPoint(x: 30, y: 30),
            viewport: CGRect(x: 10, y: 20, width: 100, height: 100),
            pointsPerPixel: CGSize(width: 0.5, height: 0.25)
        )
        XCTAssertEqual(point, CGPoint(x: 70, y: 140))
    }

    func testPixelCropRectScalesAndRounds() {
        let image = CGSize(width: 3024, height: 1964)
        XCTAssertEqual(
            ScreenGeometry.pixelCropRect(displayLocal: CGRect(x: 100, y: 50, width: 200, height: 100), scale: 2, imagePixels: image),
            CGRect(x: 200, y: 100, width: 400, height: 200)
        )
        // Fractional points round each edge to the nearest pixel.
        XCTAssertEqual(
            ScreenGeometry.pixelCropRect(displayLocal: CGRect(x: 10.3, y: 0.2, width: 20.4, height: 10), scale: 1, imagePixels: image),
            CGRect(x: 10, y: 0, width: 21, height: 10)
        )
    }

    func testPixelCropRectIsClampedToTheImage() {
        let image = CGSize(width: 200, height: 100)
        XCTAssertEqual(
            ScreenGeometry.pixelCropRect(displayLocal: CGRect(x: 80, y: 40, width: 50, height: 50), scale: 2, imagePixels: image),
            CGRect(x: 160, y: 80, width: 40, height: 20)
        )
        XCTAssertNil(ScreenGeometry.pixelCropRect(displayLocal: CGRect(x: 300, y: 0, width: 10, height: 10), scale: 1, imagePixels: image))
        XCTAssertNil(ScreenGeometry.pixelCropRect(displayLocal: .zero, scale: 2, imagePixels: image))
    }

    func testPixelAligned() {
        XCTAssertEqual(ScreenGeometry.pixelAligned(150.4, backingScale: 1), 150)
        XCTAssertEqual(ScreenGeometry.pixelAligned(150.3, backingScale: 2), 150.5)
        XCTAssertEqual(ScreenGeometry.pixelAligned(10.2, backingScale: 0), 10, "a zero scale is treated as 1×")
    }

    func testPixelAlignedCanvasRoundsToDevicePixels() {
        // 301 × 201 px at 50% is 150.5 × 100.5 pt: fine on Retina, half a pixel off on 1×.
        let content = CGSize(width: 301, height: 201)
        let retina = ScreenGeometry.pixelAlignedCanvas(contentPixels: content, pointsPerPixel: 0.5, backingScale: 2)
        XCTAssertEqual(retina.size, CGSize(width: 150.5, height: 100.5))
        XCTAssertEqual(retina.pointsPerPixel, CGSize(width: 0.5, height: 0.5))

        let standard = ScreenGeometry.pixelAlignedCanvas(contentPixels: content, pointsPerPixel: 0.5, backingScale: 1)
        XCTAssertEqual(standard.size, CGSize(width: 151, height: 101))
        XCTAssertEqual(standard.pointsPerPixel.width * content.width, 151, accuracy: 1e-9)
        XCTAssertEqual(standard.pointsPerPixel.height * content.height, 101, accuracy: 1e-9)
    }

    func testPixelAlignedCanvasHandlesEmptyContent() {
        let canvas = ScreenGeometry.pixelAlignedCanvas(contentPixels: .zero, pointsPerPixel: 0.5, backingScale: 2)
        XCTAssertEqual(canvas.size, .zero)
        XCTAssertEqual(canvas.pointsPerPixel, CGSize(width: 0.5, height: 0.5))
    }

    func testCenteredOffsetLandsOnDevicePixels() {
        XCTAssertEqual(ScreenGeometry.centeredOffset(151, in: 400, margin: 24, backingScale: 1), 125) // 124.5 rounded
        XCTAssertEqual(ScreenGeometry.centeredOffset(151, in: 400, margin: 24, backingScale: 2), 124.5)
        XCTAssertEqual(ScreenGeometry.centeredOffset(500, in: 400, margin: 24, backingScale: 2), 24, "too big to centre: keep the margin")
    }

    func testCanvasImageScaling() {
        let image = CGSize(width: 3024, height: 1964)
        XCTAssertEqual(ScreenGeometry.canvasImageScaling(imagePixels: image, devicePixelsPerImagePixel: CGSize(width: 1, height: 1)), .pixelExact)
        XCTAssertEqual(ScreenGeometry.canvasImageScaling(imagePixels: image, devicePixelsPerImagePixel: CGSize(width: 2, height: 2)), .pixelExact)
        XCTAssertEqual(ScreenGeometry.canvasImageScaling(imagePixels: image, devicePixelsPerImagePixel: CGSize(width: 1.25, height: 1.25)), .enlarged)

        // A Retina full-screen capture fitted into a smaller window.
        let fitted = ScreenGeometry.pixelAlignedCanvas(contentPixels: image, pointsPerPixel: 0.4321, backingScale: 2)
        let device = CGSize(width: fitted.pointsPerPixel.width * 2, height: fitted.pointsPerPixel.height * 2)
        XCTAssertEqual(
            ScreenGeometry.canvasImageScaling(imagePixels: image, devicePixelsPerImagePixel: device),
            .reduced(pixelSize: CGSize(width: fitted.size.width * 2, height: fitted.size.height * 2)),
            "the resampled copy must be exactly the canvas's size in screen pixels"
        )
    }

    func testEvenPixelSize() {
        let size = ScreenGeometry.evenPixelSize(CGSize(width: 100.7, height: 50.5), scale: 2)
        XCTAssertEqual(size.width, 200)
        XCTAssertEqual(size.height, 100)
        XCTAssertEqual(ScreenGeometry.evenPixelSize(CGSize(width: 0.2, height: 0.2), scale: 1).width, 2)
    }

    func testArrowHeadPointsBackFromTip() {
        let head = ArrowGeometry.head(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 100, y: 0), lineWidth: 5)
        XCTAssertEqual(head.tip, CGPoint(x: 100, y: 0))
        XCTAssertLessThan(head.left.x, 100)
        XCTAssertLessThan(head.right.x, 100)
        XCTAssertEqual(head.left.y, -head.right.y, accuracy: 0.0001)
        XCTAssertLessThan(head.base.x, 100)
        XCTAssertGreaterThan(head.base.x, head.left.x)
    }

    func testArrowOutlineTapersTowardALargeHead() {
        let outline = ArrowGeometry.outline(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 300, y: 0), lineWidth: 6)
        XCTAssertTrue(outline.contains(CGPoint(x: 300, y: 0)), "the tip is part of the outline")
        XCTAssertEqual(outline.map(\.x).min() ?? 0, -1.5, accuracy: 0.0001, "round tail sits just behind the start")

        // Half-width of the shaft near the tail and near the head.
        func halfWidth(atX x: Double) -> Double {
            outline.filter { abs($0.x - x) < 0.0001 }.map { abs($0.y) }.max() ?? 0
        }
        let headHalfWidth = outline.map { abs($0.y) }.max() ?? 0
        XCTAssertEqual(headHalfWidth, 36 * 0.55, accuracy: 0.0001, "head is six line widths long")
        XCTAssertEqual(halfWidth(atX: 300 - 36 * 0.72), 3.6, accuracy: 0.0001, "shaft is widest at the head")
        XCTAssertLessThan(outline.filter { $0.x > -0.0001 && $0.x < 1 }.map { abs($0.y) }.max() ?? 0, 3.6)
    }

    func testArrowHeadShrinksOnShortArrows() {
        let outline = ArrowGeometry.outline(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 20, y: 0), lineWidth: 6)
        let barbX = outline.max { abs($0.y) < abs($1.y) }?.x ?? 0
        XCTAssertEqual(barbX, 8, accuracy: 0.0001, "head takes at most 60% of a short arrow")
        XCTAssertTrue(ArrowGeometry.outline(from: .zero, to: .zero, lineWidth: 6).isEmpty)
    }

    func testDoubleHeadedArrowOutlineIsSymmetric() {
        let outline = ArrowGeometry.outline(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 200, y: 0), lineWidth: 6, doubleHeaded: true)
        XCTAssertTrue(outline.contains(CGPoint(x: 0, y: 0)))
        XCTAssertTrue(outline.contains(CGPoint(x: 200, y: 0)))
        for point in outline {
            XCTAssertTrue(outline.contains { abs($0.x - (200 - point.x)) < 0.0001 && abs($0.y - point.y) < 0.0001 })
        }
    }

    func testVideoEncodingDecisions() {
        XCTAssertEqual(RecordingConfiguration.supportedFrameRates, [5, 10, 15, 24, 30, 60])
        XCTAssertEqual(RecordingConfiguration.supportedGIFFrameRates, [5, 10, 15, 20, 25])
        XCTAssertEqual(VideoEncoding.codec(width: 3024, height: 1964), .h264)
        XCTAssertEqual(VideoEncoding.codec(width: 5120, height: 2880), .hevc)
        XCTAssertEqual(VideoEncoding.averageBitRate(width: 10, height: 10, framesPerSecond: 30), 2_000_000)
        XCTAssertEqual(
            VideoEncoding.averageBitRate(width: 3024, height: 1964, framesPerSecond: 5),
            Int(Double(3024 * 1964 * 5) * 0.15)
        )
        XCTAssertEqual(VideoEncoding.gifFrameCount(duration: 2.5, framesPerSecond: 10), 25)
        XCTAssertEqual(VideoEncoding.gifFrameCount(duration: 2.5, framesPerSecond: 5), 12)
        XCTAssertEqual(VideoEncoding.gifFrameCount(duration: .nan, framesPerSecond: 10), 1)
    }

    func testScreenIndexContainingPointAcrossMonitors() {
        let primary = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let right = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let upper = CGRect(x: 0, y: 982, width: 1512, height: 900)
        let frames = [primary, right, left, upper]

        XCTAssertEqual(ScreenGeometry.screenIndex(containing: CGPoint(x: 500, y: 400), in: frames), 0)
        XCTAssertEqual(ScreenGeometry.screenIndex(containing: CGPoint(x: 2000, y: 500), in: frames), 1)
        XCTAssertEqual(ScreenGeometry.screenIndex(containing: CGPoint(x: -500, y: 500), in: frames), 2)
        XCTAssertEqual(ScreenGeometry.screenIndex(containing: CGPoint(x: 500, y: 1200), in: frames), 3)

        // Shared seams pick the screen whose half-open range begins there (right / upper).
        XCTAssertEqual(ScreenGeometry.screenIndex(containing: CGPoint(x: 1512, y: 500), in: frames), 1)
        XCTAssertEqual(ScreenGeometry.screenIndex(containing: CGPoint(x: 500, y: 982), in: frames), 3)

        // Outer maxX / maxY edge falls back to closed containment.
        XCTAssertEqual(ScreenGeometry.screenIndex(containing: CGPoint(x: 3432, y: 1080), in: frames), 1)

        // Outside all screens or empty screen list returns nil.
        XCTAssertNil(ScreenGeometry.screenIndex(containing: CGPoint(x: 5000, y: 5000), in: frames))
        XCTAssertNil(ScreenGeometry.screenIndex(containing: .zero, in: []))
    }

    func testQuickAccessOriginPlacesOverlayAtBottomLeftWithMargin() {
        let primaryVisible = CGRect(x: 0, y: 78, width: 1512, height: 879) // Dock at bottom
        XCTAssertEqual(ScreenGeometry.quickAccessOrigin(in: primaryVisible), CGPoint(x: 20, y: 98))

        let rightVisible = CGRect(x: 1512, y: 0, width: 1920, height: 1055)
        XCTAssertEqual(ScreenGeometry.quickAccessOrigin(in: rightVisible), CGPoint(x: 1532, y: 20))

        let leftBelowVisible = CGRect(x: -1920, y: -1080, width: 1920, height: 1055)
        XCTAssertEqual(ScreenGeometry.quickAccessOrigin(in: leftBelowVisible, margin: 16), CGPoint(x: -1904, y: -1064))
    }
}
