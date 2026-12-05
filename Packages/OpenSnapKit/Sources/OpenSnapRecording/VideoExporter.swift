import AVFoundation
import CoreMedia
import Foundation
import OpenSnapCore

public enum VideoExportError: Error, LocalizedError {
    case noVideoTrack
    case cannotExport
    case exportFailed(Error?)

    public var errorDescription: String? {
        switch self {
        case .noVideoTrack: "The file has no video track."
        case .cannotExport: "This video can't be exported."
        case let .exportFailed(error): "Could not export the video. \(error?.localizedDescription ?? "")"
        }
    }
}

/// Writes edited copies of a video for the video editor.
public enum VideoExporter {
    /// Container for `url`'s extension: QuickTime for .mov, MPEG-4 otherwise.
    public static func fileType(for url: URL) -> AVFileType {
        url.pathExtension.lowercased() == "mov" ? .mov : .mp4
    }

    /// Cuts `range` out of the video without re-encoding ("Trim Only").
    public static func trim(_ sourceURL: URL, range: CMTimeRange, to outputURL: URL) async throws {
        let asset = AVURLAsset(url: sourceURL)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw VideoExportError.cannotExport
        }
        let fileType = fileType(for: outputURL)
        try? FileManager.default.removeItem(at: outputURL)
        session.timeRange = range
        if #available(macOS 15.0, *) {
            try await session.export(to: outputURL, as: fileType)
        } else {
            session.outputURL = outputURL
            session.outputFileType = fileType
            await withTaskCancellationHandler {
                await session.export()
            } onCancel: {
                session.cancelExport()
            }
            try Task.checkCancellation()
            guard session.status == .completed else { throw VideoExportError.exportFailed(session.error) }
        }
    }

    /// Re-encodes `range` of the video with new quality, size and audio settings ("Trim & Convert").
    ///
    /// All audio tracks (system audio and microphone) are mixed into one. `progress` (0...1) is
    /// called on a background queue.
    public static func convert(
        _ sourceURL: URL,
        range: CMTimeRange,
        settings: VideoExportSettings,
        to outputURL: URL,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws {
        let asset = AVURLAsset(url: sourceURL)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw VideoExportError.noVideoTrack
        }
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let (naturalSize, transform, nominalFrameRate) = try await videoTrack.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        let duration = try await asset.load(.duration)
        let fps = nominalFrameRate > 0 ? Double(nominalFrameRate) : 30

        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range

        // Video: decode, scale to the output size with a video composition.
        let orientedSize = CGRect(origin: .zero, size: naturalSize).applying(transform).size
        let scale = CGAffineTransform(
            scaleX: CGFloat(settings.width) / max(abs(orientedSize.width), 1),
            y: CGFloat(settings.height) / max(abs(orientedSize.height), 1)
        )
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
        layer.setTransform(transform.concatenating(scale), at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        instruction.layerInstructions = [layer]
        let composition = AVMutableVideoComposition()
        composition.renderSize = CGSize(width: settings.width, height: settings.height)
        let roundedFPS = max(1, Int(fps.rounded()))
        composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(roundedFPS))
        composition.instructions = [instruction]

        let videoOutput = AVAssetReaderVideoCompositionOutput(
            videoTracks: [videoTrack],
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        videoOutput.videoComposition = composition
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else { throw VideoExportError.cannotExport }
        reader.add(videoOutput)

        // Audio: mix every track to float PCM, then encode as AAC.
        var audioOutput: AVAssetReaderAudioMixOutput?
        if settings.includesAudio, !audioTracks.isEmpty {
            let output = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsNonInterleaved: false,
                AVLinearPCMIsBigEndianKey: false,
                AVSampleRateKey: VideoExportSettings.audioSampleRate,
                AVNumberOfChannelsKey: settings.audioChannelCount,
            ])
            output.alwaysCopiesSampleData = false
            if reader.canAdd(output) {
                reader.add(output)
                audioOutput = output
            }
        }

        try? FileManager.default.removeItem(at: outputURL)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: fileType(for: outputURL))
        let videoInput = makeVideoInput(settings: settings, framesPerSecond: fps)
        writer.add(videoInput)
        var audioInput: AVAssetWriterInput?
        if audioOutput != nil {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: VideoExportSettings.audioSampleRate,
                AVNumberOfChannelsKey: settings.audioChannelCount,
                AVEncoderBitRateKey: settings.audioBitRate,
            ])
            input.expectsMediaDataInRealTime = false
            writer.add(input)
            audioInput = input
        }

        guard reader.startReading() else { throw VideoExportError.exportFailed(reader.error) }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw VideoExportError.exportFailed(writer.error)
        }
        writer.startSession(atSourceTime: range.start)

        let start = range.start.seconds
        let length = max(range.duration.seconds, 0.001)
        let gain = Float(settings.audioGain)

        await withTaskCancellationHandler {
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    await Self.pump(videoOutput, into: videoInput, label: "video") { sample in
                        progress?(min(max((sample.presentationTimeStamp.seconds - start) / length, 0), 1))
                        return sample
                    }
                }
                if let audioOutput, let audioInput {
                    group.addTask {
                        await Self.pump(audioOutput, into: audioInput, label: "audio") { sample in
                            gain == 1 ? sample : Self.applying(gain, to: sample)
                        }
                    }
                }
            }
        } onCancel: {
            reader.cancelReading()
        }

        if Task.isCancelled {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: outputURL)
            throw CancellationError()
        }
        if reader.status == .failed {
            writer.cancelWriting()
            throw VideoExportError.exportFailed(reader.error)
        }
        writer.endSession(atSourceTime: range.end)
        await writer.finishWriting()
        guard writer.status == .completed else { throw VideoExportError.exportFailed(writer.error) }
        progress?(1)
    }

    private static func makeVideoInput(settings: VideoExportSettings, framesPerSecond fps: Double) -> AVAssetWriterInput {
        let codec = VideoEncoding.codec(width: settings.width, height: settings.height)
        let roundedFPS = max(1, Int(fps.rounded()))
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: settings.videoBitRate(framesPerSecond: fps),
            AVVideoExpectedSourceFrameRateKey: roundedFPS,
            AVVideoMaxKeyFrameIntervalKey: roundedFPS * 2,
        ]
        if codec == .h264 {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: codec == .hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: settings.width,
            AVVideoHeightKey: settings.height,
            AVVideoCompressionPropertiesKey: compression,
        ])
        input.expectsMediaDataInRealTime = false
        return input
    }

    /// Copies samples from `output` to `input` until the reader runs out (or is cancelled).
    private static func pump(
        _ output: AVAssetReaderOutput,
        into input: AVAssetWriterInput,
        label: String,
        transform: @escaping (CMSampleBuffer) -> CMSampleBuffer?
    ) async {
        let queue = DispatchQueue(label: "OpenSnap.VideoExporter.\(label)")
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let state = PumpState()
            input.requestMediaDataWhenReady(on: queue) {
                guard !state.finished else { return }
                while input.isReadyForMoreMediaData {
                    guard let sample = output.copyNextSampleBuffer() else {
                        state.finished = true
                        input.markAsFinished()
                        continuation.resume()
                        return
                    }
                    if let sample = transform(sample), !input.append(sample) {
                        // The writer failed; stop here and let the caller report its error.
                        state.finished = true
                        input.markAsFinished()
                        continuation.resume()
                        return
                    }
                }
            }
        }
    }

    /// Only touched on the pump's queue.
    private final class PumpState: @unchecked Sendable {
        var finished = false
    }

    /// A copy of a float PCM sample buffer with every sample multiplied by `gain` (clipped).
    private static func applying(_ gain: Float, to sample: CMSampleBuffer) -> CMSampleBuffer? {
        guard
            let block = CMSampleBufferGetDataBuffer(sample),
            let format = CMSampleBufferGetFormatDescription(sample)
        else { return sample }
        let length = CMBlockBufferGetDataLength(block)
        var samples = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
        let byteCount = samples.count * MemoryLayout<Float>.size
        let copyStatus = samples.withUnsafeMutableBytes { buffer in
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: byteCount, destination: buffer.baseAddress!)
        }
        guard copyStatus == kCMBlockBufferNoErr else { return sample }
        AudioGain.apply(gain, to: &samples)

        var newBlock: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: 0,
            blockBufferOut: &newBlock
        ) == kCMBlockBufferNoErr, let newBlock else { return sample }
        let replaceStatus = samples.withUnsafeBytes { buffer in
            CMBlockBufferReplaceDataBytes(
                with: buffer.baseAddress!, blockBuffer: newBlock, offsetIntoDestination: 0, dataLength: byteCount
            )
        }
        guard replaceStatus == kCMBlockBufferNoErr else { return sample }

        var result: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault,
            dataBuffer: newBlock,
            formatDescription: format,
            sampleCount: CMSampleBufferGetNumSamples(sample),
            presentationTimeStamp: sample.presentationTimeStamp,
            packetDescriptions: nil,
            sampleBufferOut: &result
        )
        return result ?? sample
    }
}
