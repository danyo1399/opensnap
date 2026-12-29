import CoreGraphics
import Foundation
import OpenSnapCore
import XCTest
@testable import OpenSnapPlatform

final class CaptureThumbnailCacheTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenSnapThumbCacheTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    func testCachesThumbnailByFileURLAndModificationDate() async throws {
        let counter = LoadCounter()
        let stubImage = try makeImage(width: 48, height: 36, gray: 120)
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
        let url = URL(fileURLWithPath: "/tmp/shot.png")

        let cache = CaptureThumbnailCache(
            modificationDateProvider: { _ in fixedDate },
            loader: { _, _, _ in
                await counter.increment()
                return stubImage
            }
        )

        let first = await cache.thumbnail(for: url, kind: .screenshot)
        let second = await cache.thumbnail(for: url, kind: .screenshot)

        XCTAssertNotNil(first)
        XCTAssertNotNil(second)
        let loads = await counter.value
        XCTAssertEqual(loads, 1)
    }

    func testModificationDateChangeInvalidatesOldEntryAndReloads() async throws {
        let counter = LoadCounter()
        let dateBox = DateBox(Date(timeIntervalSince1970: 1_000))
        let imageA = try makeImage(width: 48, height: 36, gray: 80)
        let imageB = try makeImage(width: 48, height: 36, gray: 200)
        let url = URL(fileURLWithPath: "/tmp/edited.png")

        let cache = CaptureThumbnailCache(
            modificationDateProvider: { _ in dateBox.get() },
            loader: { _, _, _ in
                let count = await counter.increment()
                return count == 1 ? imageA : imageB
            }
        )

        let first = await cache.thumbnail(for: url, kind: .screenshot)
        XCTAssertNotNil(first)

        // Advance modification date to simulate the file being overwritten.
        dateBox.set(Date(timeIntervalSince1970: 2_000))
        let second = await cache.thumbnail(for: url, kind: .screenshot)
        XCTAssertNotNil(second)

        let loads = await counter.value
        let cachedCount = await cache.cachedCount
        XCTAssertEqual(loads, 2)
        XCTAssertEqual(cachedCount, 1, "Stale entry for the same URL should be evicted")
    }

    func testConcurrentRequestsForSameKeyCoalesceIntoSingleLoad() async throws {
        let counter = LoadCounter()
        let stubImage = try makeImage(width: 48, height: 36, gray: 150)
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
        let url = URL(fileURLWithPath: "/tmp/concurrent.png")

        let cache = CaptureThumbnailCache(
            modificationDateProvider: { _ in fixedDate },
            loader: { _, _, _ in
                try? await Task.sleep(for: .milliseconds(30))
                await counter.increment()
                return stubImage
            }
        )

        let results = await withTaskGroup(of: CGImage?.self) { group in
            for _ in 0..<5 {
                group.addTask {
                    await cache.thumbnail(for: url, kind: .screenshot)
                }
            }
            var images: [CGImage?] = []
            for await image in group {
                images.append(image)
            }
            return images
        }

        XCTAssertEqual(results.compactMap { $0 }.count, 5)
        let loads = await counter.value
        XCTAssertEqual(loads, 1)
    }

    func testLRUEvictionRespectsMaxEntries() async throws {
        let counter = LoadCounter()
        let stubImage = try makeImage(width: 48, height: 36, gray: 100)
        let fixedDate = Date(timeIntervalSince1970: 1_000)
        let urlA = URL(fileURLWithPath: "/tmp/a.png")
        let urlB = URL(fileURLWithPath: "/tmp/b.png")
        let urlC = URL(fileURLWithPath: "/tmp/c.png")

        let cache = CaptureThumbnailCache(
            maxEntries: 2,
            modificationDateProvider: { _ in fixedDate },
            loader: { _, _, _ in
                await counter.increment()
                return stubImage
            }
        )

        _ = await cache.thumbnail(for: urlA, kind: .screenshot) // load 1: [A]
        _ = await cache.thumbnail(for: urlB, kind: .screenshot) // load 2: [A, B]
        _ = await cache.thumbnail(for: urlA, kind: .screenshot) // hit:    [B, A]
        _ = await cache.thumbnail(for: urlC, kind: .screenshot) // load 3: [A, C] (evicts B)

        let countAfterC = await cache.cachedCount
        XCTAssertEqual(countAfterC, 2)

        // A is still cached (no additional load).
        _ = await cache.thumbnail(for: urlA, kind: .screenshot)
        let loadsAfterA = await counter.value
        XCTAssertEqual(loadsAfterA, 3)

        // B was evicted and must reload.
        _ = await cache.thumbnail(for: urlB, kind: .screenshot)
        let loadsAfterB = await counter.value
        XCTAssertEqual(loadsAfterB, 4)
    }

    func testMissingFileInvalidatesExistingEntryAndReturnsNil() async throws {
        let dateBox = DateBox(Date(timeIntervalSince1970: 1_000))
        let stubImage = try makeImage(width: 48, height: 36, gray: 100)
        let url = URL(fileURLWithPath: "/tmp/deleted.png")

        let cache = CaptureThumbnailCache(
            modificationDateProvider: { _ in dateBox.get() },
            loader: { _, _, _ in stubImage }
        )

        let first = await cache.thumbnail(for: url, kind: .screenshot)
        XCTAssertNotNil(first)
        let countBefore = await cache.cachedCount
        XCTAssertEqual(countBefore, 1)

        dateBox.set(nil)
        let second = await cache.thumbnail(for: url, kind: .screenshot)
        XCTAssertNil(second)
        let countAfter = await cache.cachedCount
        XCTAssertEqual(countAfter, 0)
    }

    func testRealDiskModificationDateChangeReloadsThumbnail() async throws {
        let url = tempDir.appendingPathComponent("real.png")
        try ImageWriter.write(try makeImage(width: 80, height: 60, gray: 30), to: url, format: .png, scale: 1)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: url.path)

        let counter = LoadCounter()
        let cache = CaptureThumbnailCache(
            pixelSize: CGSize(width: 48, height: 36),
            loader: { fileURL, kind, pixelSize in
                await counter.increment()
                return await CaptureMediaLoader.loadThumbnail(for: fileURL, kind: kind, pixelSize: pixelSize)
            }
        )

        let thumb1 = await cache.thumbnail(for: url, kind: .screenshot)
        XCTAssertEqual(thumb1?.width, 48)
        XCTAssertEqual(thumb1?.height, 36)

        // Same file and modification date hits cache.
        _ = await cache.thumbnail(for: url, kind: .screenshot)
        let loadsAfterHit = await counter.value
        XCTAssertEqual(loadsAfterHit, 1)

        // Overwrite file with a newer modification date -> cache invalidates and reloads.
        try ImageWriter.write(try makeImage(width: 80, height: 60, gray: 230), to: url, format: .png, scale: 1)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 2_000)], ofItemAtPath: url.path)

        let thumb2 = await cache.thumbnail(for: url, kind: .screenshot)
        XCTAssertEqual(thumb2?.width, 48)
        XCTAssertEqual(thumb2?.height, 36)
        let loadsAfterEdit = await counter.value
        XCTAssertEqual(loadsAfterEdit, 2)

        await cache.clear()
        let countAfterClear = await cache.cachedCount
        XCTAssertEqual(countAfterClear, 0)
    }

    // MARK: - Helpers

    private func makeImage(width: Int, height: Int, gray: UInt8) throws -> CGImage {
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw XCTSkip("Could not create CGContext")
        }
        let c = CGFloat(gray) / 255
        context.setFillColor(red: c, green: c, blue: c, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }
}

private actor LoadCounter {
    private(set) var value = 0

    @discardableResult
    func increment() -> Int {
        value += 1
        return value
    }
}

private final class DateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date?

    init(_ date: Date?) {
        self.date = date
    }

    func get() -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return date
    }

    func set(_ newDate: Date?) {
        lock.lock()
        defer { lock.unlock() }
        date = newDate
    }
}
