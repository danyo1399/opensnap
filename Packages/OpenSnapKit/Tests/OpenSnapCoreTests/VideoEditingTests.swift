import XCTest
@testable import OpenSnapCore

final class VideoEditingTests: XCTestCase {
    func testTrimHandlesStayOrderedAndInside() {
        var trim = TrimRange(duration: 10)
        XCTAssertTrue(trim.isFullLength)
        trim.setStart(-3)
        XCTAssertEqual(trim.start, 0)
        trim.setStart(4)
        trim.setEnd(2)
        XCTAssertEqual(trim.end, 4 + TrimRange.minimumLength, accuracy: 1e-9)
        trim.setEnd(20)
        XCTAssertEqual(trim.end, 10)
        trim.setStart(12)
        XCTAssertEqual(trim.start, 10 - TrimRange.minimumLength, accuracy: 1e-9)
        XCTAssertFalse(trim.isFullLength)
    }

    func testTrimOfAVeryShortVideo() {
        var trim = TrimRange(duration: 0.1)
        trim.setStart(0.05)
        XCTAssertEqual(trim.start, 0)
        XCTAssertEqual(trim.end, 0.1)
        XCTAssertEqual(TrimRange(duration: .nan).duration, 0)
    }

    func testTimelineMapping() {
        let trim = TrimRange(duration: 8)
        XCTAssertEqual(trim.time(atX: 50, width: 200), 2)
        XCTAssertEqual(trim.time(atX: -10, width: 200), 0)
        XCTAssertEqual(trim.time(atX: 500, width: 200), 8)
        XCTAssertEqual(trim.x(for: 6, width: 200), 150)
        XCTAssertEqual(TrimRange(duration: 0).x(for: 1, width: 200), 0)
    }

    func testClampedPlayhead() {
        var trim = TrimRange(duration: 10)
        trim.setStart(2)
        trim.setEnd(5)
        XCTAssertEqual(trim.clamped(1), 2)
        XCTAssertEqual(trim.clamped(3), 3)
        XCTAssertEqual(trim.clamped(9), 5)
    }

    func testFormatting() {
        XCTAssertEqual(TrimRange.formatted(0), "0:00.0")
        XCTAssertEqual(TrimRange.formatted(3.24), "0:03.2")
        XCTAssertEqual(TrimRange.formatted(59.96), "1:00.0")
        XCTAssertEqual(TrimRange.formatted(725), "12:05.0")
    }

    func testDimensionsKeepAspectAndStayEven() {
        let scaled = VideoDimensions.scaled(width: 1138, height: 170, by: 0.5)
        XCTAssertEqual(scaled.width, 570)
        XCTAssertEqual(scaled.height, 86)
        XCTAssertEqual(VideoDimensions.scaled(width: 1920, height: 1080, by: 1).width, 1920)

        let byWidth = VideoDimensions.height(forWidth: 960, originalWidth: 1920, originalHeight: 1080)
        XCTAssertEqual(byWidth.width, 960)
        XCTAssertEqual(byWidth.height, 540)

        let byHeight = VideoDimensions.width(forHeight: 721, originalWidth: 1920, originalHeight: 1080)
        XCTAssertEqual(byHeight.height, 722)
        XCTAssertEqual(byHeight.width, 1284)
    }

    func testDimensionsNeverUpscaleOrCollapse() {
        let big = VideoDimensions.height(forWidth: 5000, originalWidth: 1920, originalHeight: 1080)
        XCTAssertEqual(big.width, 1920)
        XCTAssertEqual(big.height, 1080)
        let tiny = VideoDimensions.height(forWidth: 0, originalWidth: 1920, originalHeight: 1080)
        XCTAssertEqual(tiny.width, 2)
        XCTAssertEqual(tiny.height, 2)
    }

    func testBitRateAndEstimate() {
        var settings = VideoExportSettings(width: 1920, height: 1080)
        settings.quality = .highest
        XCTAssertEqual(settings.videoBitRate(framesPerSecond: 30), Int(1920.0 * 1080 * 30 * 0.15))
        settings.quality = .lowest
        XCTAssertLessThan(settings.videoBitRate(framesPerSecond: 30), Int(1920.0 * 1080 * 30 * 0.03))
        // Tiny videos still get a usable floor; an unknown frame rate counts as 30 fps.
        let small = VideoExportSettings(width: 100, height: 100)
        XCTAssertEqual(small.videoBitRate(framesPerSecond: 0), 150_000)

        settings.quality = .medium
        let video = settings.estimatedFileSize(duration: 10, framesPerSecond: 30, hasAudio: false)
        let withAudio = settings.estimatedFileSize(duration: 10, framesPerSecond: 30, hasAudio: true)
        XCTAssertEqual(withAudio - video, 128_000 * 10 / 8)
        settings.audio = .mute
        XCTAssertEqual(settings.estimatedFileSize(duration: 10, framesPerSecond: 30, hasAudio: true), video)
        XCTAssertEqual(settings.estimatedFileSize(duration: 0, framesPerSecond: 30, hasAudio: true), 0)
    }

    func testAudioSettings() {
        var settings = VideoExportSettings(width: 2, height: 2)
        XCTAssertEqual(settings.audioGain, 1)
        settings.volume = 1.5
        XCTAssertEqual(settings.audioGain, 1, "volume only applies in .volume mode")
        settings.audio = .volume
        XCTAssertEqual(settings.audioGain, 1.5)
        settings.volume = 9
        XCTAssertEqual(settings.audioGain, 2)
        settings.audio = .mono
        XCTAssertEqual(settings.audioChannelCount, 1)
        XCTAssertTrue(settings.includesAudio)
        settings.audio = .mute
        XCTAssertFalse(settings.includesAudio)
    }

    func testAudioGainClips() {
        var samples: [Float] = [0.25, -0.75, 0.6]
        AudioGain.apply(2, to: &samples)
        XCTAssertEqual(samples, [0.5, -1, 1])
    }

    func testKeystrokeAndEditorPreferencesDefaultOff() throws {
        let prefs = Preferences()
        XCTAssertFalse(prefs.recording.showsKeystrokes)
        XCTAssertEqual(prefs.recording.keystrokeFilter, .allKeys)
        XCTAssertFalse(prefs.afterCapture.opensVideoEditor)
    }
}
