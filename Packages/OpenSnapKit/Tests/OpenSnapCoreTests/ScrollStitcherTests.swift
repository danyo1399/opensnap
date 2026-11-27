import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
@testable import OpenSnapCore

final class ScrollStitcherTests: XCTestCase {
    private let width = 160
    private let viewport = 120

    // MARK: Scrolling down

    func testStitchesFramesScrolledDownByVaryingAmounts() {
        let page = Page(width: width, height: 1_000, seed: 1)
        var stitcher = ScrollStitcher()
        var offset = 0
        XCTAssertEqual(stitcher.add(page.frame(at: 0, height: viewport)), .started)
        for step in [7, 30, 2, 55, 90, 13, 64, 1, 40] {
            offset += step
            XCTAssertEqual(stitcher.add(page.frame(at: offset, height: viewport)), .scrolled(step))
        }
        XCTAssertEqual(stitcher.image, page.rows(0 ..< offset + viewport))
        XCTAssertEqual(stitcher.offset, offset)
    }

    func testRandomScrollSequenceReproducesThePage() {
        let page = Page(width: width, height: 3_000, seed: 2)
        var random = SplitMix64(seed: 99)
        var stitcher = ScrollStitcher()
        var offset = 0
        stitcher.add(page.frame(at: 0, height: viewport))
        while offset + viewport < page.height {
            offset = min(page.height - viewport, offset + Int(random.next() % 80) + 1)
            stitcher.add(page.frame(at: offset, height: viewport))
        }
        XCTAssertEqual(stitcher.image, page.image)
    }

    func testIdenticalFramesAreUnchanged() {
        let page = Page(width: width, height: 400, seed: 3)
        var stitcher = ScrollStitcher()
        stitcher.add(page.frame(at: 0, height: viewport))
        XCTAssertEqual(stitcher.add(page.frame(at: 0, height: viewport)), .unchanged)
        XCTAssertEqual(stitcher.height, viewport)
    }

    func testChangeInPlaceIsNotAScroll() {
        let page = Page(width: width, height: 400, seed: 4)
        var stitcher = ScrollStitcher()
        stitcher.add(page.frame(at: 0, height: viewport))
        // A blinking caret: a few pixels in one band change.
        var changed = page.frame(at: 0, height: viewport)
        changed = changed.replacingPixels(rows: 50 ..< 58, columns: 30 ..< 32, seed: 5)
        XCTAssertEqual(stitcher.add(changed), .unchanged)
        XCTAssertEqual(stitcher.height, viewport)
    }

    // MARK: Fixed header and footer

    func testStickyHeaderAndFooterAppearOnce() {
        let page = Page(width: width, height: 900, seed: 6)
        let header = Page(width: width, height: 18, seed: 7).image
        let footer = Page(width: width, height: 12, seed: 8).image
        let body = viewport - header.height - footer.height

        var stitcher = ScrollStitcher()
        var offset = 0
        stitcher.add(page.frame(at: 0, height: body, header: header, footer: footer))
        for step in [20, 35, 5, 60, 44, 70] {
            offset += step
            XCTAssertEqual(stitcher.add(page.frame(at: offset, height: body, header: header, footer: footer)), .scrolled(step))
        }

        let expected = stack([header, page.rows(0 ..< offset + body), footer])
        XCTAssertEqual(stitcher.image, expected)
    }

    func testFooterThatAppearsMidCaptureEndsUpAtTheBottom() {
        let page = Page(width: width, height: 900, seed: 9)
        let footer = Page(width: width, height: 20, seed: 10).image

        var stitcher = ScrollStitcher()
        stitcher.add(page.frame(at: 0, height: viewport))
        stitcher.add(page.frame(at: 30, height: viewport))
        // A cookie bar slides in over the bottom of the region, then stays.
        stitcher.add(page.frame(at: 60, height: viewport - footer.height, footer: footer))
        stitcher.add(page.frame(at: 100, height: viewport - footer.height, footer: footer))
        stitcher.add(page.frame(at: 150, height: viewport - footer.height, footer: footer))

        let expected = stack([page.rows(0 ..< 150 + viewport - footer.height), footer])
        XCTAssertEqual(stitcher.image, expected)
    }

    // MARK: Scrolling back, losing track

    func testScrollingBackUpKeepsCapturedContent() {
        let page = Page(width: width, height: 900, seed: 11)
        var stitcher = ScrollStitcher()
        stitcher.add(page.frame(at: 0, height: viewport))
        for offset in [40, 80, 50, 20] { stitcher.add(page.frame(at: offset, height: viewport)) }
        XCTAssertEqual(stitcher.image, page.rows(0 ..< 80 + viewport))
        XCTAssertEqual(stitcher.offset, 20)

        for offset in [60, 100, 140] { stitcher.add(page.frame(at: offset, height: viewport)) }
        XCTAssertEqual(stitcher.image, page.rows(0 ..< 140 + viewport))
    }

    func testJumpWithoutOverlapIsLostAndRecovers() {
        let page = Page(width: width, height: 900, seed: 12)
        var stitcher = ScrollStitcher()
        stitcher.add(page.frame(at: 0, height: viewport))
        stitcher.add(page.frame(at: 50, height: viewport))

        XCTAssertEqual(stitcher.add(page.frame(at: 400, height: viewport)), .lost)
        XCTAssertEqual(stitcher.image, page.rows(0 ..< 50 + viewport))

        // Scrolling back into range picks up from the last good frame.
        XCTAssertEqual(stitcher.add(page.frame(at: 120, height: viewport)), .scrolled(70))
        XCTAssertEqual(stitcher.image, page.rows(0 ..< 120 + viewport))
    }

    // MARK: Noise

    func testOverlayScrollBarDoesNotBreakMatching() {
        let page = Page(width: width, height: 900, seed: 13)
        let bar = width - 6 ..< width
        var stitcher = ScrollStitcher()
        var offset = 0
        stitcher.add(page.frame(at: 0, height: viewport).replacingPixels(rows: 0 ..< viewport, columns: bar, seed: 100))
        for (index, step) in [25, 40, 10, 60].enumerated() {
            offset += step
            let frame = page.frame(at: offset, height: viewport)
                .replacingPixels(rows: 0 ..< viewport, columns: bar, seed: UInt64(101 + index))
            XCTAssertEqual(stitcher.add(frame), .scrolled(step))
        }
        let image = stitcher.image!
        XCTAssertEqual(image.height, offset + viewport)
        XCTAssertEqual(image.cropping(columns: 0 ..< bar.lowerBound), page.rows(0 ..< offset + viewport).cropping(columns: 0 ..< bar.lowerBound))
    }

    func testBlankGapsInThePageStillLineUp() {
        let page = Page(width: width, height: 900, seed: 14, blankRuns: [200 ..< 280, 500 ..< 560])
        var stitcher = ScrollStitcher()
        var offset = 0
        stitcher.add(page.frame(at: 0, height: viewport))
        while offset + viewport < page.height {
            offset = min(page.height - viewport, offset + 23)
            stitcher.add(page.frame(at: offset, height: viewport))
        }
        XCTAssertEqual(stitcher.image, page.image)
    }

    // MARK: Limits

    func testStopsAtMaximumHeight() {
        let page = Page(width: width, height: 900, seed: 15)
        var configuration = ScrollStitcher.Configuration()
        configuration.maximumHeight = 200
        var stitcher = ScrollStitcher(configuration: configuration)
        stitcher.add(page.frame(at: 0, height: viewport))
        XCTAssertEqual(stitcher.add(page.frame(at: 50, height: viewport)), .scrolled(50))
        XCTAssertEqual(stitcher.add(page.frame(at: 100, height: viewport)), .limitReached)
        XCTAssertTrue(stitcher.hasReachedLimit)
        XCTAssertEqual(stitcher.add(page.frame(at: 150, height: viewport)), .limitReached)
        XCTAssertEqual(stitcher.image, page.rows(0 ..< 200))
    }

    func testRejectsFramesOfADifferentSize() {
        let page = Page(width: width, height: 400, seed: 16)
        var stitcher = ScrollStitcher()
        stitcher.add(page.frame(at: 0, height: viewport))
        XCTAssertEqual(stitcher.add(page.frame(at: 10, height: viewport - 1)), .sizeMismatch)
        XCTAssertEqual(stitcher.height, viewport)
    }

    func testNoImageBeforeTheFirstFrame() {
        XCTAssertNil(ScrollStitcher().image)
        XCTAssertEqual(ScrollStitcher().height, 0)
    }

    // MARK: Downsampling

    func testDownsampleFitsAndNeverUpscales() {
        let image = Page(width: 100, height: 1_000, seed: 17).image
        let preview = image.downsampled(toFitWidth: 50, height: 100)
        XCTAssertEqual(preview.width, 10)
        XCTAssertEqual(preview.height, 100)
        XCTAssertEqual(preview.pixel(x: 0, y: 0), image.pixel(x: 5, y: 5))

        let small = Page(width: 20, height: 10, seed: 18).image
        XCTAssertEqual(small.downsampled(toFitWidth: 200, height: 200), small)
    }

    // MARK: Helpers

    private func stack(_ images: [PixelImage]) -> PixelImage {
        PixelImage(width: images[0].width, height: images.reduce(0) { $0 + $1.height }, pixels: images.flatMap(\.pixels))
    }
}

final class AutoScrollTests: XCTestCase {
    func testStepScalesWithTheRegionAndIsClamped() {
        XCTAssertEqual(AutoScroll.step(forViewportHeight: 800), 24)
        XCTAssertEqual(AutoScroll.step(forViewportHeight: 50), 4)
        XCTAssertEqual(AutoScroll.step(forViewportHeight: 5_000), 40)
    }

    func testReversesOnceIfTheFirstMovementGoesUp() {
        var auto = AutoScroll(startedAt: 0)
        XCTAssertEqual(auto.wheelDelta(forViewportHeight: 800), -24)
        auto.record(.scrolled(-10), at: 0.1)
        XCTAssertEqual(auto.wheelDelta(forViewportHeight: 800), 24)
        auto.record(.scrolled(-10), at: 0.2)
        XCTAssertEqual(auto.direction, 1)
    }

    func testDoesNotReverseAfterMovingDown() {
        var auto = AutoScroll(startedAt: 0)
        auto.record(.scrolled(30), at: 0.1)
        auto.record(.scrolled(-5), at: 0.2)
        XCTAssertEqual(auto.direction, -1)
    }

    func testFinishesWhenNothingMovesForTheIdleTimeout() {
        var auto = AutoScroll(startedAt: 10, idleTimeout: 1.5)
        auto.record(.scrolled(30), at: 11)
        auto.record(.unchanged, at: 12)
        XCTAssertFalse(auto.isFinished(at: 12.4))
        XCTAssertTrue(auto.isFinished(at: 12.5))
    }

    func testFinishesAtTheHeightLimit() {
        var auto = AutoScroll(startedAt: 0)
        auto.record(.limitReached, at: 0.1)
        XCTAssertTrue(auto.isFinished(at: 0.1))
    }
}

final class SidePanelPlacementTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)
    private let size = CGSize(width: 160, height: 300)

    func testGoesRightOfTheSelectionWhenThereIsRoom() {
        let frame = SelectionEditing.sidePanelFrame(size: size, beside: CGRect(x: 100, y: 100, width: 400, height: 500), within: bounds)
        XCTAssertEqual(frame, CGRect(x: 512, y: 100, width: 160, height: 300))
    }

    func testFallsBackToTheLeft() {
        let frame = SelectionEditing.sidePanelFrame(size: size, beside: CGRect(x: 400, y: 100, width: 500, height: 500), within: bounds)
        XCTAssertEqual(frame, CGRect(x: 228, y: 100, width: 160, height: 300))
    }

    func testGoesInsideAFullWidthSelectionAndStaysOnScreen() {
        let frame = SelectionEditing.sidePanelFrame(size: size, beside: CGRect(x: 0, y: 600, width: 1000, height: 200), within: bounds)
        XCTAssertEqual(frame, CGRect(x: 820, y: 492, width: 160, height: 300))
    }
}

// MARK: - Synthetic pages

/// A tall "web page" of text-like lines (random pixels) separated by blank rows.
private struct Page {
    let width: Int
    let height: Int
    let image: PixelImage

    init(width: Int, height: Int, seed: UInt64, blankRuns: [Range<Int>] = []) {
        self.width = width
        self.height = height
        var random = SplitMix64(seed: seed)
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0 ..< height where row % 16 < 11 && !blankRuns.contains(where: { $0.contains(row) }) {
            // Indented "text" leaves a blank margin, like real pages.
            for x in 8 ..< width - 8 {
                let value = UInt8(truncatingIfNeeded: random.next())
                let index = (row * width + x) * 4
                pixels[index] = value
                pixels[index + 1] = value &+ 40
                pixels[index + 2] = value &+ 80
                pixels[index + 3] = 255
            }
        }
        image = PixelImage(width: width, height: height, pixels: pixels)
    }

    func rows(_ range: Range<Int>) -> PixelImage { image.rows(range) }

    /// What a region shows when scrolled `offset` rows down: optional fixed header and footer
    /// around `height` rows of the page.
    func frame(at offset: Int, height: Int, header: PixelImage? = nil, footer: PixelImage? = nil) -> PixelImage {
        let parts = [header, rows(offset ..< offset + height), footer].compactMap { $0 }
        return PixelImage(width: width, height: parts.reduce(0) { $0 + $1.height }, pixels: parts.flatMap(\.pixels))
    }
}

private struct SplitMix64 {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private extension PixelImage {
    func pixel(x: Int, y: Int) -> [UInt8] {
        let index = (y * width + x) * 4
        return Array(pixels[index ..< index + 4])
    }

    func replacingPixels(rows: Range<Int>, columns: Range<Int>, seed: UInt64) -> PixelImage {
        var random = SplitMix64(seed: seed)
        var copy = pixels
        for y in rows {
            for x in columns {
                let index = (y * width + x) * 4
                copy[index] = UInt8(truncatingIfNeeded: random.next())
                copy[index + 1] = UInt8(truncatingIfNeeded: random.next())
            }
        }
        return PixelImage(width: width, height: height, pixels: copy)
    }

    func cropping(columns: Range<Int>) -> PixelImage {
        var out: [UInt8] = []
        for y in 0 ..< height {
            out += pixels[(y * width + columns.lowerBound) * 4 ..< (y * width + columns.upperBound) * 4]
        }
        return PixelImage(width: columns.count, height: height, pixels: out)
    }
}
