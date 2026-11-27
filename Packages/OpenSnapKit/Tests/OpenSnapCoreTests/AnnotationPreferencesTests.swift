import Foundation
import XCTest
@testable import OpenSnapCore

final class AnnotationPreferencesTests: XCTestCase {
    func testRGBAColorFormatting() {
        XCTAssertEqual(RGBAColor.black.hexString, "#000000")
        XCTAssertEqual(RGBAColor.black.rgbString, "rgb(0, 0, 0)")
        XCTAssertEqual(RGBAColor.black.hslString, "hsl(0, 0%, 0%)")

        XCTAssertEqual(RGBAColor.white.hexString, "#FFFFFF")
        XCTAssertEqual(RGBAColor.white.rgbString, "rgb(255, 255, 255)")
        XCTAssertEqual(RGBAColor.white.hslString, "hsl(0, 0%, 100%)")

        let pureRed = RGBAColor(red: 1, green: 0, blue: 0)
        XCTAssertEqual(pureRed.hexString, "#FF0000")
        XCTAssertEqual(pureRed.rgbString, "rgb(255, 0, 0)")
        XCTAssertEqual(pureRed.hslString, "hsl(0, 100%, 50%)")

        let pureBlue = RGBAColor(red: 0, green: 0, blue: 1)
        XCTAssertEqual(pureBlue.formatted(as: .hex), "#0000FF")
        XCTAssertEqual(pureBlue.formatted(as: .rgb), "rgb(0, 0, 255)")
        XCTAssertEqual(pureBlue.formatted(as: .hsl), "hsl(240, 100%, 50%)")

        let custom = RGBAColor(red: 0x3B / 255.0, green: 0x82 / 255.0, blue: 0xF6 / 255.0)
        XCTAssertEqual(custom.hexString, "#3B82F6")
        XCTAssertEqual(custom.rgbString, "rgb(59, 130, 246)")
    }

    func testToolStylePresetScaleRoundTrip() {
        let preset = ToolStylePreset(color: .blue, lineWidth: 6, isFilled: true, fontSize: 24, arrowStyle: .open)
        let style2x = preset.annotationStyle(scale: 2)
        XCTAssertEqual(style2x.lineWidth, 12)
        XCTAssertEqual(style2x.fontSize, 48)
        XCTAssertEqual(style2x.color, .blue)
        XCTAssertTrue(style2x.isFilled)
        XCTAssertEqual(style2x.arrowStyle, .open)

        let roundTripped = ToolStylePreset.from(style2x, scale: 2)
        XCTAssertEqual(roundTripped, preset)
    }

    func testAnnotationPreferencesPerToolAndCodable() throws {
        var prefs = AnnotationPreferences()
        XCTAssertEqual(prefs.style(for: "highlight").color, .yellow)
        XCTAssertEqual(prefs.style(for: "arrow").color, .red)

        let textPreset = ToolStylePreset(color: .blue, lineWidth: 2, isFilled: false, fontSize: 28, arrowStyle: .filled)
        prefs.setStyle(textPreset, for: "text")
        prefs.setStyle(ToolStylePreset(color: .green, lineWidth: 8, isFilled: true, fontSize: 18, arrowStyle: .tapered), for: "arrow")
        prefs.colorInspectorFormat = .hsl

        XCTAssertEqual(prefs.style(for: "text"), textPreset)
        let data = try JSONEncoder().encode(prefs)
        let decoded = try JSONDecoder().decode(AnnotationPreferences.self, from: data)
        XCTAssertEqual(decoded, prefs)
    }
}
