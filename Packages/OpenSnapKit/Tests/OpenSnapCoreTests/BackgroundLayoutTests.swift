import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
@testable import OpenSnapCore

final class BackgroundLayoutTests: XCTestCase {
    private func settings(_ change: (inout BackgroundSettings) -> Void) -> BackgroundSettings {
        var settings = BackgroundSettings()
        change(&settings)
        return settings
    }

    func testPaddingAndInsetScaleWithTheCapture() {
        let layout = BackgroundLayout(
            imageSize: CGSize(width: 200, height: 100),
            settings: settings { $0.padding = 10; $0.inset = 5 },
            scale: 2
        )
        XCTAssertEqual(layout.canvasSize, CGSize(width: 260, height: 160))
        XCTAssertEqual(layout.frame, CGRect(x: 20, y: 20, width: 220, height: 120))
        XCTAssertEqual(layout.imageRect, CGRect(x: 30, y: 30, width: 200, height: 100))
    }

    func testRatioGrowsTheShortSide() {
        let wide = BackgroundLayout(imageSize: CGSize(width: 100, height: 100), settings: settings { $0.padding = 0; $0.ratio = .sixteenNine }, scale: 1)
        XCTAssertEqual(wide.canvasSize, CGSize(width: 178, height: 100))
        XCTAssertEqual(wide.imageRect.origin, CGPoint(x: 39, y: 0), "centred in the extra width")

        let tall = BackgroundLayout(imageSize: CGSize(width: 160, height: 90), settings: settings { $0.padding = 0; $0.ratio = .square }, scale: 1)
        XCTAssertEqual(tall.canvasSize, CGSize(width: 160, height: 160))
    }

    func testAlignmentSitsFlushWithTheEdge() {
        let layout = BackgroundLayout(
            imageSize: CGSize(width: 100, height: 50),
            settings: settings { $0.padding = 20; $0.alignment = BackgroundAlignment(x: 1, y: 0) },
            scale: 1
        )
        XCTAssertEqual(layout.frame.origin, CGPoint(x: 40, y: 0))
        XCTAssertEqual(BackgroundAlignment.grid.count, 9)
        XCTAssertEqual(BackgroundAlignment.grid[4], .center)
    }

    func testBalancedRegionUsesTheSmallestMargin() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 100)
        let content = CGRect(x: 10, y: 30, width: 50, height: 40) // margins: left 10, right 40, top 30, bottom 30
        XCTAssertEqual(BackgroundLayout.balancedRegion(content: content, within: rect), CGRect(x: 0, y: 20, width: 70, height: 60))
        XCTAssertEqual(BackgroundLayout.balancedRegion(content: .null, within: rect), rect)
    }

    func testGradientEndpointsSpanTheRect() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 50)
        let horizontal = GradientFill([.red, .blue], angle: 0).endpoints(in: rect)
        XCTAssertEqual(horizontal.start.x, 0, accuracy: 0.001)
        XCTAssertEqual(horizontal.end.x, 100, accuracy: 0.001)
        XCTAssertEqual(horizontal.start.y, 25, accuracy: 0.001)
        let vertical = GradientFill([.red, .blue], angle: 90).endpoints(in: rect)
        XCTAssertEqual(vertical.start.y, 0, accuracy: 0.001)
        XCTAssertEqual(vertical.end.y, 50, accuracy: 0.001)
    }

    func testSettingsDecodeWithMissingKeysAndRoundTrip() throws {
        let decoded = try JSONDecoder().decode(BackgroundSettings.self, from: Data(#"{"padding": 12}"#.utf8))
        XCTAssertEqual(decoded.padding, 12)
        XCTAssertEqual(decoded.ratio, .auto)

        var settings = BackgroundSettings()
        settings.fill = .blurredImage(URL(fileURLWithPath: "/tmp/wall.jpg"))
        settings.alignment = BackgroundAlignment(x: 0, y: 1)
        XCTAssertEqual(try JSONDecoder().decode(BackgroundSettings.self, from: JSONEncoder().encode(settings)), settings)

        var doc = AnnotationDocument(canvasSize: CGSize(width: 10, height: 10))
        doc.background = settings
        XCTAssertEqual(try JSONDecoder().decode(AnnotationDocument.self, from: JSONEncoder().encode(doc)), doc)
    }

    func testLibraryPersistsInPreferences() throws {
        var prefs = Preferences()
        prefs.background.presets = [BackgroundPreset(name: "Blog", settings: BackgroundSettings())]
        prefs.background.wallpapers = [URL(fileURLWithPath: "/tmp/a.png")]
        let decoded = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
        XCTAssertEqual(decoded.background, prefs.background)

        // Older preferences without the key still load.
        let merged = try PreferencesStore.decodeMerged(Data(#"{"historyLimit": 5}"#.utf8), decoder: JSONDecoder(), encoder: JSONEncoder())
        XCTAssertEqual(merged.background, BackgroundLibrary())
        XCTAssertEqual(merged.historyLimit, 5)
    }
}
