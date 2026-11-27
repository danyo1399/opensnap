import AppKit
import AVFoundation
import AVKit
import OpenSnapCore
import SwiftUI

/// The video editor shown after a recording: trim with handles on a filmstrip, then either cut
/// without re-encoding ("Trim Only") or re-encode with a new quality, size and soundtrack
/// ("Trim & Convert"). Both overwrite the video file.
@MainActor
public final class VideoEditorWindowController: NSWindowController, NSWindowDelegate {
    private let model: VideoEditorModel
    private let onSaved: @MainActor (URL) -> Void
    private let onClose: @MainActor (VideoEditorWindowController) -> Void
    private var exportTask: Task<Void, Never>?

    /// - Parameters:
    ///   - onSaved: Called with the video's URL after the edited version replaced it.
    ///   - onClose: Called when the window closes, saved or not.
    public init(
        videoURL: URL,
        onSaved: @escaping @MainActor (URL) -> Void,
        onClose: @escaping @MainActor (VideoEditorWindowController) -> Void
    ) {
        model = VideoEditorModel(videoURL: videoURL)
        self.onSaved = onSaved
        self.onClose = onClose

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 740),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = videoURL.lastPathComponent
        window.appearance = NSAppearance(named: .darkAqua)
        window.minSize = NSSize(width: 680, height: 600)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self

        window.contentView = NSHostingView(rootView: VideoEditorView(
            model: model,
            onCancel: { [weak self] in self?.cancel() },
            onSave: { [weak self] convert in self?.save(convert: convert) }
        ))
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public var videoURL: URL { model.videoURL }

    /// Shows the window (again) and loads the video the first time.
    public func present() {
        if model.isLoaded || window?.isVisible == true {
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        Task {
            do {
                try await model.load()
            } catch {
                showError(error, thenClose: true)
            }
        }
    }

    private func save(convert: Bool) {
        guard exportTask == nil, model.isLoaded else { return }
        exportTask = Task {
            defer { exportTask = nil }
            do {
                try await model.export(convert: convert)
                onSaved(model.videoURL)
                close()
            } catch is CancellationError {
                // Cancelled from the Cancel button; keep editing.
            } catch {
                showError(error, thenClose: false)
            }
        }
    }

    /// Cancels a running export, or closes the editor without saving.
    private func cancel() {
        if let exportTask {
            exportTask.cancel()
        } else {
            close()
        }
    }

    private func showError(_ error: Error, thenClose: Bool) {
        guard let window else { return }
        NSAlert(error: error).beginSheetModal(for: window) { [weak self] _ in
            if thenClose { self?.close() }
        }
    }

    public func windowWillClose(_ notification: Notification) {
        exportTask?.cancel()
        model.tearDown()
        onClose(self)
    }
}

// MARK: - Model

@MainActor
final class VideoEditorModel: ObservableObject {
    let videoURL: URL
    let player: AVPlayer

    @Published private(set) var isLoaded = false
    @Published private(set) var originalWidth = 0
    @Published private(set) var originalHeight = 0
    @Published private(set) var framesPerSecond: Double = 30
    @Published private(set) var hasAudio = false
    @Published private(set) var originalFileSize = 0
    @Published private(set) var thumbnails: [CGImage] = []
    @Published private(set) var trim = TrimRange(duration: 0)
    @Published private(set) var playhead: Double = 0
    @Published private(set) var isPlaying = false
    @Published var settings = VideoExportSettings(width: 2, height: 2)
    /// 0...1 while exporting, otherwise `nil`.
    @Published private(set) var exportProgress: Double?

    private var timeObserver: Any?

    static let thumbnailCount = 12

    init(videoURL: URL) {
        self.videoURL = videoURL
        player = AVPlayer(url: videoURL)
        player.actionAtItemEnd = .pause
    }

    var isExporting: Bool { exportProgress != nil }

    func load() async throws {
        let asset = AVURLAsset(url: videoURL)
        let duration = try await asset.load(.duration).seconds
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw VideoExportError.noVideoTrack
        }
        let (naturalSize, transform, nominalFrameRate) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        let oriented = CGRect(origin: .zero, size: naturalSize).applying(transform).size
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        hasAudio = !audioTracks.isEmpty
        originalWidth = Int(abs(oriented.width).rounded())
        originalHeight = Int(abs(oriented.height).rounded())
        framesPerSecond = nominalFrameRate > 0 ? Double(nominalFrameRate) : 30
        originalFileSize = (try? videoURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        settings = VideoExportSettings(width: originalWidth, height: originalHeight)
        trim = TrimRange(duration: duration)
        addTimeObserver()
        isLoaded = true
        await loadThumbnails(asset, duration: duration)
    }

    func tearDown() {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    // MARK: Playback

    func togglePlay() {
        guard isLoaded else { return }
        if isPlaying {
            pause()
        } else {
            if playhead < trim.start || playhead >= trim.end - 0.05 { seek(to: trim.start) }
            player.play()
            isPlaying = true
        }
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func scrub(to time: Double) {
        pause()
        seek(to: trim.clamped(time))
    }

    func setTrimStart(_ time: Double) {
        pause()
        trim.setStart(time)
        seek(to: trim.start)
    }

    func setTrimEnd(_ time: Double) {
        pause()
        trim.setEnd(time)
        seek(to: trim.end)
    }

    private func seek(to time: Double) {
        playhead = time
        player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func addTimeObserver() {
        let interval = CMTime(value: 1, timescale: 30)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.playerTimeChanged(time.seconds) }
        }
    }

    private func playerTimeChanged(_ time: Double) {
        guard isPlaying, time.isFinite else { return }
        playhead = time
        // Stop at the end of the kept range, or when the player reached the end of the file.
        if time >= trim.end - 0.01 || player.timeControlStatus == .paused {
            pause()
            if time >= trim.end - 0.01 { seek(to: trim.end) }
        }
    }

    private func loadThumbnails(_ asset: AVAsset, duration: Double) async {
        guard duration > 0 else { return }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 320, height: 160)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        var images: [CGImage] = []
        for index in 0..<Self.thumbnailCount {
            let time = duration * (Double(index) + 0.5) / Double(Self.thumbnailCount)
            if let image = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image {
                images.append(image)
            }
        }
        thumbnails = images
    }

    // MARK: Settings

    /// The Dimensions menu: one entry per scale preset.
    var dimensionPresets: [(label: String, width: Int, height: Int)] {
        VideoDimensions.scalePresets.map { factor in
            let size = VideoDimensions.scaled(width: originalWidth, height: originalHeight, by: factor)
            let suffix = factor == 1 ? "  (Original)" : "  (\(Int(factor * 100))%)"
            return ("\(size.width) × \(size.height)\(suffix)", size.width, size.height)
        }
    }

    /// Index into `dimensionPresets`, or -1 for a custom size.
    var selectedDimensionPreset: Int {
        get {
            dimensionPresets.firstIndex { $0.width == settings.width && $0.height == settings.height } ?? -1
        }
        set {
            guard dimensionPresets.indices.contains(newValue) else { return }
            settings.width = dimensionPresets[newValue].width
            settings.height = dimensionPresets[newValue].height
        }
    }

    func setWidth(_ width: Int) {
        let size = VideoDimensions.height(forWidth: width, originalWidth: originalWidth, originalHeight: originalHeight)
        settings.width = size.width
        settings.height = size.height
    }

    func setHeight(_ height: Int) {
        let size = VideoDimensions.width(forHeight: height, originalWidth: originalWidth, originalHeight: originalHeight)
        settings.width = size.width
        settings.height = size.height
    }

    var estimatedConvertedSize: Int {
        settings.estimatedFileSize(duration: trim.length, framesPerSecond: framesPerSecond, hasAudio: hasAudio)
    }

    var estimatedTrimmedSize: Int {
        guard trim.duration > 0 else { return originalFileSize }
        return Int(Double(originalFileSize) * trim.length / trim.duration)
    }

    // MARK: Export

    /// Writes the edited video to a temporary file, then replaces the original with it.
    func export(convert: Bool) async throws {
        pause()
        let range = CMTimeRange(
            start: CMTime(seconds: trim.start, preferredTimescale: 600),
            end: CMTime(seconds: trim.end, preferredTimescale: 600)
        )
        let fileExtension = videoURL.pathExtension.isEmpty ? "mp4" : videoURL.pathExtension
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenSnap-edit-\(UUID().uuidString)")
            .appendingPathExtension(fileExtension)

        exportProgress = 0
        defer { exportProgress = nil }
        do {
            if convert {
                try await VideoExporter.convert(videoURL, range: range, settings: settings, to: tempURL) { [weak self] value in
                    Task { @MainActor in
                        guard let self, self.exportProgress != nil else { return }
                        self.exportProgress = value
                    }
                }
            } else {
                try await VideoExporter.trim(videoURL, range: range, to: tempURL)
            }
            try Task.checkCancellation()
            player.replaceCurrentItem(with: nil)
            _ = try FileManager.default.replaceItemAt(videoURL, withItemAt: tempURL)
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw error
        }
    }
}

// MARK: - Views

private struct VideoEditorView: View {
    @ObservedObject var model: VideoEditorModel
    let onCancel: @MainActor () -> Void
    let onSave: @MainActor (_ convert: Bool) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                PlayerView(player: model.player)
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { model.togglePlay() }
            }
            .frame(minHeight: 220, maxHeight: .infinity)

            VStack(spacing: 14) {
                timelineBar
                HStack(alignment: .top, spacing: 14) {
                    videoPanel
                    audioPanel
                }
                .disabled(model.isExporting || !model.isLoaded)
                footer
            }
            .padding(18)
        }
        .background(Color(white: 0.14))
    }

    private var timelineBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                Button { model.togglePlay() } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 50)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(model.isPlaying ? "Pause" : "Play")

                TrimTimeline(model: model)
                    .frame(height: 50)
                    .disabled(model.isExporting)
            }
            HStack {
                Text("Start \(TrimRange.formatted(model.trim.start))")
                Spacer()
                Text("Length \(TrimRange.formatted(model.trim.length))")
                Spacer()
                Text("End \(TrimRange.formatted(model.trim.end))")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.leading, 54)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.07)))
    }

    private var videoPanel: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 12) {
            GridRow {
                Text("Video quality:").gridColumnAlignment(.trailing)
                HStack {
                    Slider(
                        value: Binding(
                            get: { Double(model.settings.quality.rawValue) },
                            set: { model.settings.quality = VideoExportQuality(rawValue: Int($0.rounded())) ?? .medium }
                        ),
                        in: 0...Double(VideoExportQuality.allCases.count - 1),
                        step: 1
                    )
                    Text(model.settings.quality.title)
                        .frame(width: 58, alignment: .leading)
                        .foregroundStyle(.secondary)
                }
            }
            GridRow {
                Text("Dimensions:")
                Picker("Dimensions", selection: Binding(
                    get: { model.selectedDimensionPreset },
                    set: { model.selectedDimensionPreset = $0 }
                )) {
                    ForEach(Array(model.dimensionPresets.enumerated()), id: \.offset) { index, preset in
                        Text(preset.label).tag(index)
                    }
                    if model.selectedDimensionPreset == -1 {
                        Text("Custom").tag(-1)
                    }
                }
                .labelsHidden()
            }
            GridRow {
                Text("Width:")
                TextField("Width", value: Binding(get: { model.settings.width }, set: { model.setWidth($0) }), format: .number.grouping(.never))
                    .labelsHidden()
                    .frame(width: 80)
            }
            GridRow {
                Text("Height:")
                TextField("Height", value: Binding(get: { model.settings.height }, set: { model.setHeight($0) }), format: .number.grouping(.never))
                    .labelsHidden()
                    .frame(width: 80)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.07)))
    }

    private var audioPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Audio:", selection: $model.settings.audio) {
                ForEach(AudioAdjustment.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.radioGroup)

            VStack(spacing: 2) {
                Slider(value: $model.settings.volume, in: VideoExportSettings.volumeRange)
                HStack {
                    Text("0%")
                    Spacer()
                    Text("\(Int((model.settings.volume * 100).rounded()))%").monospacedDigit()
                    Spacer()
                    Text("200%")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .disabled(model.settings.audio != .volume)
            .padding(.leading, 52)

            if model.isLoaded, !model.hasAudio {
                Text("This video has no sound.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(!model.hasAudio)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.07)))
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button(model.isExporting ? "Stop" : "Cancel", action: onCancel)
                .keyboardShortcut(.cancelAction)

            if let progress = model.exportProgress {
                ProgressView(value: progress)
                    .frame(width: 160)
                Text("Exporting…").foregroundStyle(.secondary)
            } else if model.isLoaded {
                Text("Estimated file size: ~\(Self.formatBytes(model.estimatedConvertedSize))")
                    .foregroundStyle(.secondary)
                    .help("Trim Only keeps the original encoding: ~\(Self.formatBytes(model.estimatedTrimmedSize))")
            }

            Spacer()

            Button("Trim Only") { onSave(false) }
                .disabled(!model.isLoaded || model.isExporting || model.trim.isFullLength)
                .help("Cut the video without re-encoding it")
            Button("Trim & Convert") { onSave(true) }
                .keyboardShortcut(.defaultAction)
                .disabled(!model.isLoaded || model.isExporting)
                .help("Re-encode with the quality, size and audio settings above")
        }
    }

    private static func formatBytes(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

/// Filmstrip with yellow trim handles and a playhead. Click or drag on the strip to scrub.
private struct TrimTimeline: View {
    @ObservedObject var model: VideoEditorModel
    @State private var startDragOrigin: Double?
    @State private var endDragOrigin: Double?

    private let handleWidth: CGFloat = 12
    private let border: CGFloat = 3

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            let trackWidth = max(geometry.size.width - handleWidth * 2, 1)
            let trim = model.trim
            let startX = trim.x(for: trim.start, width: trackWidth)
            let endX = trim.x(for: trim.end, width: trackWidth)
            let playheadX = trim.x(for: model.playhead, width: trackWidth)

            ZStack(alignment: .topLeading) {
                filmstrip(width: trackWidth, height: height)
                    .overlay(alignment: .leading) {
                        Rectangle().fill(Color.black.opacity(0.6)).frame(width: startX)
                    }
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(Color.black.opacity(0.6)).frame(width: trackWidth - endX)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        model.scrub(to: trim.time(atX: value.location.x, width: trackWidth))
                    })
                    .offset(x: handleWidth)

                // Selection frame: top and bottom edges plus a handle on each side.
                Rectangle().fill(Color.yellow)
                    .frame(width: endX - startX + handleWidth * 2, height: border)
                    .offset(x: startX)
                    .allowsHitTesting(false)
                Rectangle().fill(Color.yellow)
                    .frame(width: endX - startX + handleWidth * 2, height: border)
                    .offset(x: startX, y: height - border)
                    .allowsHitTesting(false)

                handle
                    .frame(width: handleWidth, height: height)
                    .offset(x: startX)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        let origin = startDragOrigin ?? model.trim.start
                        startDragOrigin = origin
                        model.setTrimStart(origin + Double(value.translation.width / trackWidth) * trim.duration)
                    }.onEnded { _ in startDragOrigin = nil })
                    .help("Drag to trim the start")

                handle
                    .frame(width: handleWidth, height: height)
                    .offset(x: endX + handleWidth)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        let origin = endDragOrigin ?? model.trim.end
                        endDragOrigin = origin
                        model.setTrimEnd(origin + Double(value.translation.width / trackWidth) * trim.duration)
                    }.onEnded { _ in endDragOrigin = nil })
                    .help("Drag to trim the end")

                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.white)
                    .frame(width: 3, height: height + 6)
                    .shadow(color: .black.opacity(0.5), radius: 1)
                    .offset(x: handleWidth + playheadX - 1.5, y: -3)
                    .allowsHitTesting(false)
            }
        }
    }

    private var handle: some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(Color.yellow)
            .overlay(
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.black.opacity(0.55))
                    .frame(width: 2, height: 14)
            )
            .contentShape(Rectangle())
    }

    @ViewBuilder
    private func filmstrip(width: CGFloat, height: CGFloat) -> some View {
        let images = model.thumbnails
        if images.isEmpty {
            Rectangle().fill(Color.white.opacity(0.1)).frame(width: width, height: height)
        } else {
            HStack(spacing: 0) {
                ForEach(images.indices, id: \.self) { index in
                    Image(decorative: images[index], scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: width / CGFloat(images.count), height: height)
                        .clipped()
                }
            }
            .frame(width: width, height: height)
        }
    }
}

private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.showsFullScreenToggleButton = false
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {}
}
