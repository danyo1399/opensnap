import AVFoundation
import CoreMedia
import Foundation
import OpenSnapCore
import ScreenCaptureKit

public enum RecordingError: Error, LocalizedError {
    case displayNotFound
    case alreadyRecording
    case notRecording
    case writerFailed(Error?)
    case noFramesCaptured

    public var errorDescription: String? {
        switch self {
        case .displayNotFound: "The selected display is no longer available."
        case .alreadyRecording: "A recording is already in progress."
        case .notRecording: "No recording is in progress."
        case let .writerFailed(error): "Could not write the video file. \(error?.localizedDescription ?? "")"
        case .noFramesCaptured: "The recording didn't capture any frames."
        }
    }
}

public struct RecordingTarget: Equatable {
    public var displayID: CGDirectDisplayID
    /// Region of the display in display-local points (top-left origin); `nil` records the whole display.
    public var sourceRect: CGRect?

    public init(displayID: CGDirectDisplayID, sourceRect: CGRect? = nil) {
        self.displayID = displayID
        self.sourceRect = sourceRect
    }
}

/// Records a display (or part of one) to an MP4 file with ScreenCaptureKit + AVAssetWriter.
///
/// All writer state is touched only on `sampleQueue`, which is also the queue ScreenCaptureKit
/// delivers sample buffers on.
///
/// Pausing drops samples while paused and shifts later timestamps back by the paused time, so the
/// file plays without a gap (`PauseTimeline`).
///
/// TODO (see docs/ROADMAP.md): click highlighting, webcam overlay, mixing microphone and system
/// audio into one track.
public final class ScreenRecorder: NSObject, @unchecked Sendable {
    public let configuration: RecordingConfiguration
    public var excludedBundleIdentifiers: Set<String>
    /// Windows recorded even though their app is excluded, e.g. the keystroke overlay. They must
    /// be on screen when `start` is called.
    public var includedWindowIDs: Set<CGWindowID> = []
    /// Called (on an arbitrary queue) if ScreenCaptureKit stops the stream on its own,
    /// e.g. the display was disconnected or the user revoked permission.
    public var onStreamStopped: (@Sendable (Error) -> Void)?

    private let sampleQueue = DispatchQueue(label: "OpenSnap.ScreenRecorder.samples", qos: .userInitiated)
    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var systemAudioInput: AVAssetWriterInput?
    private var microphoneInput: AVAssetWriterInput?
    private var sessionStarted = false
    private var pauseTimeline = PauseTimeline()
    private var outputURL: URL?

    public init(
        configuration: RecordingConfiguration,
        excludedBundleIdentifiers: Set<String> = Set([Bundle.main.bundleIdentifier].compactMap { $0 })
    ) {
        self.configuration = configuration
        self.excludedBundleIdentifiers = excludedBundleIdentifiers
    }

    public var isRecording: Bool { stream != nil }

    public func start(target: RecordingTarget, outputURL: URL) async throws {
        guard stream == nil else { throw RecordingError.alreadyRecording }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: includedWindowIDs.isEmpty)
        guard let display = content.displays.first(where: { $0.displayID == target.displayID }) else {
            throw RecordingError.displayNotFound
        }
        let excludedApps = content.applications.filter { excludedBundleIdentifiers.contains($0.bundleIdentifier) }
        let includedWindows = content.windows.filter { includedWindowIDs.contains($0.windowID) }
        let filter = SCContentFilter(display: display, excludingApplications: excludedApps, exceptingWindows: includedWindows)
        let scale = CGFloat(filter.pointPixelScale)
        let region = target.sourceRect ?? CGRect(origin: .zero, size: filter.contentRect.size)
        let (width, height) = ScreenGeometry.evenPixelSize(region.size, scale: scale)

        let streamConfiguration = makeStreamConfiguration(width: width, height: height, sourceRect: target.sourceRect)
        let writer = try makeWriter(outputURL: outputURL, width: width, height: height)

        let stream = SCStream(filter: filter, configuration: streamConfiguration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        if configuration.capturesSystemAudio {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue)
        }
        if #available(macOS 15.0, *), configuration.capturesMicrophone {
            try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: sampleQueue)
        }

        sampleQueue.sync {
            self.writer = writer
            self.sessionStarted = false
            self.pauseTimeline = PauseTimeline()
        }
        self.outputURL = outputURL
        self.stream = stream

        do {
            try await stream.startCapture()
        } catch {
            self.stream = nil
            sampleQueue.sync { writer.cancelWriting() }
            throw error
        }
    }

    /// Stops recording and finalizes the file. Returns the URL passed to `start`.
    public func stop() async throws -> URL {
        guard let stream, let outputURL else { throw RecordingError.notRecording }
        self.stream = nil
        try? await stream.stopCapture()

        let (writer, hadFrames): (AVAssetWriter?, Bool) = sampleQueue.sync {
            videoInput?.markAsFinished()
            systemAudioInput?.markAsFinished()
            microphoneInput?.markAsFinished()
            let result = (self.writer, sessionStarted)
            self.writer = nil
            return result
        }
        guard let writer else { throw RecordingError.notRecording }
        guard hadFrames else {
            writer.cancelWriting()
            throw RecordingError.noFramesCaptured
        }

        await writer.finishWriting()
        guard writer.status == .completed else { throw RecordingError.writerFailed(writer.error) }
        return outputURL
    }

    /// Stops recording and deletes the partial file.
    public func cancel() async {
        guard let stream else { return }
        self.stream = nil
        try? await stream.stopCapture()
        let writer: AVAssetWriter? = sampleQueue.sync {
            let writer = self.writer
            self.writer = nil
            return writer
        }
        writer?.cancelWriting()
        if let outputURL { try? FileManager.default.removeItem(at: outputURL) }
    }

    public var isPaused: Bool {
        sampleQueue.sync { pauseTimeline.isPaused }
    }

    /// Stops writing samples until `resume()`; the paused time is cut from the file.
    public func pause() {
        let now = Self.hostTimeSeconds()
        sampleQueue.sync { pauseTimeline.pause(at: now) }
    }

    public func resume() {
        let now = Self.hostTimeSeconds()
        sampleQueue.sync { pauseTimeline.resume(at: now) }
    }

    /// ScreenCaptureKit stamps samples with the host-time clock.
    private static func hostTimeSeconds() -> Double {
        CMClockGetTime(CMClockGetHostTimeClock()).seconds
    }

    // MARK: Setup

    private func makeStreamConfiguration(width: Int, height: Int, sourceRect: CGRect?) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        if let sourceRect { config.sourceRect = sourceRect }
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(configuration.framesPerSecond, 1)))
        config.showsCursor = configuration.showsCursor
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.queueDepth = 6

        config.capturesAudio = configuration.capturesSystemAudio
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        if #available(macOS 15.0, *) {
            config.captureMicrophone = configuration.capturesMicrophone
        }
        return config
    }

    private func makeWriter(outputURL: URL, width: Int, height: Int) throws -> AVAssetWriter {
        try? FileManager.default.removeItem(at: outputURL)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)

        let codec = VideoEncoding.codec(width: width, height: height)
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: VideoEncoding.averageBitRate(
                width: width, height: height, framesPerSecond: configuration.framesPerSecond
            ),
            AVVideoExpectedSourceFrameRateKey: configuration.framesPerSecond,
            AVVideoMaxKeyFrameIntervalKey: configuration.framesPerSecond * 2,
        ]
        if codec == .h264 {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: codec == .hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compression,
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = true
        writer.add(videoInput)
        self.videoInput = videoInput

        systemAudioInput = nil
        microphoneInput = nil
        if configuration.capturesSystemAudio {
            let input = Self.makeAudioInput()
            writer.add(input)
            systemAudioInput = input
        }
        if #available(macOS 15.0, *), configuration.capturesMicrophone {
            let input = Self.makeAudioInput()
            writer.add(input)
            microphoneInput = input
        }

        guard writer.startWriting() else { throw RecordingError.writerFailed(writer.error) }
        return writer
    }

    private static func makeAudioInput() -> AVAssetWriterInput {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 160_000,
        ]
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        return input
    }

    /// ScreenCaptureKit also delivers "idle"/"blank" status buffers when nothing changed; only
    /// complete frames carry pixels.
    private static func isCompleteFrame(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard
            let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
            let rawStatus = attachments.first?[.status] as? Int,
            let status = SCFrameStatus(rawValue: rawStatus)
        else { return false }
        return status == .complete
    }
}

// MARK: - SCStreamOutput / SCStreamDelegate

extension ScreenRecorder: SCStreamOutput, SCStreamDelegate {
    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        // Runs on sampleQueue.
        guard sampleBuffer.isValid, let writer, writer.status == .writing else { return }
        guard let sampleBuffer = adjustedForPauses(sampleBuffer) else { return }

        switch type {
        case .screen:
            guard Self.isCompleteFrame(sampleBuffer) else { return }
            if !sessionStarted {
                writer.startSession(atSourceTime: sampleBuffer.presentationTimeStamp)
                sessionStarted = true
            }
            if let videoInput, videoInput.isReadyForMoreMediaData {
                videoInput.append(sampleBuffer)
            }
        case .audio:
            append(sampleBuffer, to: systemAudioInput)
        default:
            if #available(macOS 15.0, *), type == .microphone {
                append(sampleBuffer, to: microphoneInput)
            }
        }
    }

    /// Drops samples taken while paused and shifts later ones back by the paused time.
    private func adjustedForPauses(_ sampleBuffer: CMSampleBuffer) -> CMSampleBuffer? {
        let time = sampleBuffer.presentationTimeStamp
        guard time.isValid else { return sampleBuffer }
        guard let adjusted = pauseTimeline.adjustedTime(time.seconds) else { return nil }
        let offsetSeconds = time.seconds - adjusted
        guard offsetSeconds > 0 else { return sampleBuffer }
        let offset = CMTime(seconds: offsetSeconds, preferredTimescale: 1_000_000_000)

        var count: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        guard count > 0 else { return sampleBuffer }
        var timings = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: count)
        CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: count, arrayToFill: &timings, entriesNeededOut: &count)
        for index in timings.indices {
            timings[index].presentationTimeStamp = CMTimeSubtract(timings[index].presentationTimeStamp, offset)
            if timings[index].decodeTimeStamp.isValid {
                timings[index].decodeTimeStamp = CMTimeSubtract(timings[index].decodeTimeStamp, offset)
            }
        }
        var retimed: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sampleBuffer,
            sampleTimingEntryCount: count,
            sampleTimingArray: &timings,
            sampleBufferOut: &retimed
        )
        return retimed
    }

    private func append(_ sampleBuffer: CMSampleBuffer, to input: AVAssetWriterInput?) {
        // Audio before the first video frame would start the timeline early; drop it.
        guard sessionStarted, let input, input.isReadyForMoreMediaData else { return }
        input.append(sampleBuffer)
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStreamStopped?(error)
    }
}
