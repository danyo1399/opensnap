import Foundation
import XCTest
@testable import OpenSnapCore

final class CaptureHistoryTests: XCTestCase {
    private var fileURL: URL!

    override func setUp() {
        super.setUp()
        fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenSnapTests-\(UUID().uuidString)")
            .appendingPathComponent("history.json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent())
        super.tearDown()
    }

    private func record(_ name: String, kind: CaptureKind = .screenshot) -> CaptureRecord {
        CaptureRecord(date: Date(timeIntervalSince1970: 1_000), kind: kind, fileURL: URL(fileURLWithPath: "/shots/\(name)"))
    }

    func testNewestFirstAndPersisted() {
        let store = CaptureHistoryStore(fileURL: fileURL)
        store.add(record("a.png"))
        store.add(record("b.mp4", kind: .video))

        let reloaded = CaptureHistoryStore(fileURL: fileURL)
        XCTAssertEqual(reloaded.records.map(\.fileURL.lastPathComponent), ["b.mp4", "a.png"])
        XCTAssertEqual(reloaded.records.first?.kind, .video)
    }

    func testLimitTrimsOldest() {
        let store = CaptureHistoryStore(fileURL: fileURL, limit: 2)
        ["1", "2", "3"].forEach { store.add(record($0)) }
        XCTAssertEqual(store.records.map(\.fileURL.lastPathComponent), ["3", "2"])
    }

    func testReAddingSameFileMovesItToTop() {
        let store = CaptureHistoryStore(fileURL: fileURL)
        store.add(record("a"))
        store.add(record("b"))
        store.add(record("a"))
        XCTAssertEqual(store.records.map(\.fileURL.lastPathComponent), ["a", "b"])
    }

    func testPruneMissingFiles() {
        let store = CaptureHistoryStore(fileURL: fileURL)
        store.add(record("keep"))
        store.add(record("gone"))
        store.pruneMissingFiles { $0.lastPathComponent == "keep" }
        XCTAssertEqual(store.records.map(\.fileURL.lastPathComponent), ["keep"])
    }
}
