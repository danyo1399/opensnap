import Foundation
import XCTest
@testable import OpenSnapCore

final class FileNameTemplateTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private let date = Date(timeIntervalSince1970: 1_795_000_000) // 2026-11-18 11:06:40 UTC

    func testDefaultPattern() {
        let name = FileNameTemplate.default.fileName(for: date, kind: .screenshot, timeZone: utc)
        XCTAssertEqual(name, "OpenSnap Screenshot 2026-11-18 at 11.06.40")
    }

    func testAllTokens() {
        let template = FileNameTemplate(pattern: "{kind}_{date}_{time}_{timestamp}")
        XCTAssertEqual(
            template.fileName(for: date, kind: .video, timeZone: utc),
            "Recording_2026-11-18_11.06.40_1795000000"
        )
    }

    func testInvalidCharactersAreReplaced() {
        let template = FileNameTemplate(pattern: "a/b:c\nd")
        XCTAssertEqual(template.fileName(for: date, kind: .gif, timeZone: utc), "a-b-c-d")
    }

    func testLeadingDotsAndEmptyPatternsFallBack() {
        XCTAssertEqual(FileNameTemplate(pattern: "..hidden").fileName(for: date, kind: .gif, timeZone: utc), "hidden")
        XCTAssertEqual(
            FileNameTemplate(pattern: "   ").fileName(for: date, kind: .gif, timeZone: utc),
            "OpenSnap GIF 2026-11-18 at 11.06.40"
        )
    }
}

final class OutputLocationTests: XCTestCase {
    func testDefaultDirectoryIsOpensnapInHome() {
        let expected = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("opensnap")
        XCTAssertEqual(OutputLocation.defaultDirectory.standardizedFileURL, expected.standardizedFileURL)
    }

    func testUniqueURLAppendsCounter() {
        let dir = URL(fileURLWithPath: "/captures")
        let taken: Set<String> = ["/captures/shot.png", "/captures/shot (2).png"]
        let url = OutputLocation.uniqueURL(in: dir, baseName: "shot", fileExtension: "png") { taken.contains($0.path) }
        XCTAssertEqual(url.path, "/captures/shot (3).png")
    }

    func testUniqueURLReturnsPlainNameWhenFree() {
        let url = OutputLocation.uniqueURL(in: URL(fileURLWithPath: "/c"), baseName: "x", fileExtension: "mp4") { _ in false }
        XCTAssertEqual(url.lastPathComponent, "x.mp4")
    }
}
