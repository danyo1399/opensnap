import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import OpenSnapCore
import UniformTypeIdentifiers
import XCTest
@testable import OpenSnapPlatform

final class CaptureMediaLoaderTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenSnapMediaLoaderTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    func testLoadsRetinaScreenshotPreservingDimensionsAndScale() async throws {
        let image = try makeSolidImage(width: 120, height: 80, r: 220, g: 40, b: 40)
        let url = tempDir.appendingPathComponent("retina.png")
        try ImageWriter.write(image, to: url, format: .png, scale: 2)

        let preview = try await CaptureMediaLoader.loadPreview(for: url, kind: .screenshot)
        XCTAssertEqual(preview.image.width, 120)
        XCTAssertEqual(preview.image.height, 80)
        XCTAssertEqual(preview.scale, 2, accuracy: 0.01)
    }

    func testLoadsStandardScreenshotWithScaleOne() async throws {
        let image = try makeSolidImage(width: 64, height: 48, r: 40, g: 180, b: 80)
        let url = tempDir.appendingPathComponent("standard.jpg")
        try ImageWriter.write(image, to: url, format: .jpeg, scale: 1)

        let preview = try await CaptureMediaLoader.loadPreview(for: url, kind: .screenshot)
        XCTAssertEqual(preview.image.width, 64)
        XCTAssertEqual(preview.image.height, 48)
        XCTAssertEqual(preview.scale, 1, accuracy: 0.01)
    }

    func testLoadsGIFFirstFrameWithScaleOne() async throws {
        let frame1 = try makeSolidImage(width: 80, height: 60, r: 30, g: 90, b: 220)
        let frame2 = try makeSolidImage(width: 80, height: 60, r: 220, g: 180, b: 30)
        let url = tempDir.appendingPathComponent("clip.gif")
        try writeGIF(frames: [frame1, frame2], to: url)

        let preview = try await CaptureMediaLoader.loadPreview(for: url, kind: .gif)
        XCTAssertEqual(preview.image.width, 80)
        XCTAssertEqual(preview.image.height, 60)
        XCTAssertEqual(preview.scale, 1)
    }

    func testLoadsVideoPosterFrame() async throws {
        let url = tempDir.appendingPathComponent("recording.mp4")
        try await writeVideo(width: 64, height: 48, to: url)

        let preview = try await CaptureMediaLoader.loadPreview(for: url, kind: .video)
        XCTAssertEqual(preview.image.width, 64)
        XCTAssertEqual(preview.image.height, 48)
        XCTAssertEqual(preview.scale, 1)
    }

    func testMissingFileThrowsFileMissingForAllKinds() async {
        for kind in CaptureKind.allCases {
            let missing = tempDir.appendingPathComponent("missing-\(kind.rawValue).dat")
            do {
                _ = try await CaptureMediaLoader.loadPreview(for: missing, kind: kind)
                XCTFail("Expected fileMissing error for \(kind)")
            } catch let error as CaptureMediaError {
                XCTAssertEqual(error, .fileMissing(missing))
            } catch {
                XCTFail("Unexpected error for \(kind): \(error)")
            }
        }
    }

    func testCorruptFilesThrowUnreadableForAllKinds() async throws {
        for kind in CaptureKind.allCases {
            let corrupt = tempDir.appendingPathComponent("corrupt-\(kind.rawValue).dat")
            try Data("not valid media bytes".utf8).write(to: corrupt)

            do {
                _ = try await CaptureMediaLoader.loadPreview(for: corrupt, kind: kind)
                XCTFail("Expected unreadableFile error for \(kind)")
            } catch let error as CaptureMediaError {
                XCTAssertEqual(error, .unreadableFile(corrupt))
            } catch {
                XCTFail("Unexpected error for \(kind): \(error)")
            }
        }

        // A directory at the URL should also be rejected as unreadable rather than crashing.
        do {
            _ = try await CaptureMediaLoader.loadPreview(for: tempDir, kind: .screenshot)
            XCTFail("Expected unreadableFile error for directory")
        } catch let error as CaptureMediaError {
            XCTAssertEqual(error, .unreadableFile(tempDir))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testLoadThumbnailRendersTargetPixelSizeForAllKinds() async throws {
        let targetSize = CGSize(width: 48, height: 36)

        let pngURL = tempDir.appendingPathComponent("thumb.png")
        try ImageWriter.write(try makeSolidImage(width: 200, height: 100, r: 200, g: 100, b: 50), to: pngURL, format: .png, scale: 2)
        let pngThumb = await CaptureMediaLoader.loadThumbnail(for: pngURL, kind: .screenshot, pixelSize: targetSize)
        XCTAssertEqual(pngThumb?.width, 48)
        XCTAssertEqual(pngThumb?.height, 36)

        let gifURL = tempDir.appendingPathComponent("thumb.gif")
        try writeGIF(frames: [try makeSolidImage(width: 100, height: 100, r: 50, g: 150, b: 200)], to: gifURL)
        let gifThumb = await CaptureMediaLoader.loadThumbnail(for: gifURL, kind: .gif, pixelSize: targetSize)
        XCTAssertEqual(gifThumb?.width, 48)
        XCTAssertEqual(gifThumb?.height, 36)

        let mp4URL = tempDir.appendingPathComponent("thumb.mp4")
        try await writeVideo(width: 64, height: 48, to: mp4URL)
        let mp4Thumb = await CaptureMediaLoader.loadThumbnail(for: mp4URL, kind: .video, pixelSize: targetSize)
        XCTAssertEqual(mp4Thumb?.width, 48)
        XCTAssertEqual(mp4Thumb?.height, 36)

        let missingURL = tempDir.appendingPathComponent("does-not-exist.png")
        let missingThumb = await CaptureMediaLoader.loadThumbnail(for: missingURL, kind: .screenshot, pixelSize: targetSize)
        XCTAssertNil(missingThumb)
    }

    // MARK: - Fixtures

    private func makeSolidImage(width: Int, height: Int, r: UInt8, g: UInt8, b: UInt8) throws -> CGImage {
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
        context.setFillColor(red: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    private func writeGIF(frames: [CGImage], to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.gif.identifier as CFString, frames.count, nil
        ) else {
            throw XCTSkip("Could not create GIF destination")
        }
        let frameProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1],
        ]
        for frame in frames {
            CGImageDestinationAddImage(destination, frame, frameProperties as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    private func writeVideo(width: Int, height: Int, to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
            ]
        )
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        let pool = try XCTUnwrap(adaptor.pixelBufferPool)
        for frameIndex in 0..<2 {
            var pixelBuffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
            let buffer = try XCTUnwrap(pixelBuffer)
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                memset(base, frameIndex == 0 ? 180 : 90, CVPixelBufferGetBytesPerRow(buffer) * height)
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(5))
            }
            adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frameIndex), timescale: 30))
        }

        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }
}
