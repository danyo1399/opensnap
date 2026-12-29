import AppKit
import Observation
import OpenSnapAnnotation
import OpenSnapCapture
import OpenSnapCore
import OpenSnapPlatform
import OpenSnapRecording

/// Owns the app's services and runs every user-facing flow (capture → save/copy → Quick Access).
/// Menu items, global shortcuts and the Quick Access overlay all call into this.
@MainActor
@Observable
final class AppCoordinator {
    static let recentCapturesMenuLimit = 10
    private static let menuThumbnailPointSize = NSSize(width: 24, height: 18)

    let preferences: PreferencesModel
    private(set) var recentCaptures: [CaptureRecord] = []
    private(set) var recentCaptureThumbnails: [UUID: NSImage] = [:]
    private(set) var isRecording = false
    private(set) var isRecordingPaused = false
    private(set) var isBusy = false
    private(set) var pinnedImageCount = 0

    private let history: CaptureHistoryStore
    private let screenshots = ScreenshotService()
    private let quickAccess: QuickAccessController
    private let pins = PinnedImageController()
    private let thumbnailCache = CaptureThumbnailCache(pixelSize: CGSize(width: 48, height: 36))
    @ObservationIgnored private var selfTimer: SelfTimerCountdown?
    @ObservationIgnored private var activeRecording: ActiveRecording?
    @ObservationIgnored private var lastAreaSelection: ScreenSelection?
    @ObservationIgnored private var recentCaptureLoadTask: Task<Void, Never>?
    @ObservationIgnored private var thumbnailRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var editors: [AnnotationEditorWindowController] = [] {
        didSet { updateDockIcon() }
    }
    @ObservationIgnored private var videoEditors: [VideoEditorWindowController] = [] {
        didSet { updateDockIcon() }
    }

    init() {
        preferences = PreferencesModel()
        quickAccess = QuickAccessController()
        history = CaptureHistoryStore(fileURL: CaptureHistoryStore.defaultFileURL)
        history.limit = preferences.value.historyLimit
        history.pruneMissingFiles()
        recentCaptures = history.records
        pins.onCountChanged = { [weak self] count in self?.pinnedImageCount = count }
        refreshRecentCaptureThumbnails()
    }

    func start() {
        GlobalShortcuts.register(with: self)
        if !Permissions.hasScreenRecordingAccess {
            Permissions.requestScreenRecordingAccess()
        }
    }

    // MARK: - Screenshots

    /// Takes a screenshot. `destination` overrides the "After capture" preferences for the
    /// dedicated shortcuts (Capture Area & Copy / Save / Annotate / Pin).
    func capture(_ mode: CaptureMode, destination: CaptureDestination = .afterCaptureSettings) {
        guard !isBusy, !isRecording else { return }
        Task { await performCapture(mode, destination: destination) }
    }

    /// Select an area, count down, then capture it. Triggering it again during the countdown cancels.
    func captureWithSelfTimer() {
        if let selfTimer {
            selfTimer.cancel()
            return
        }
        guard !isBusy, !isRecording else { return }
        let delay = SelfTimer.delay(forStoredValue: preferences.value.selfTimerSeconds)
        Task { await performCapture(.area, destination: .afterCaptureSettings, selfTimerDelay: delay) }
    }

    private func performCapture(_ mode: CaptureMode, destination: CaptureDestination, selfTimerDelay: Int = 0) async {
        guard ensureScreenRecordingPermission() else { return }
        isBusy = true
        defer { isBusy = false }

        do {
            // nil = cancelled
            guard let captured = try await captureImage(mode, selfTimerDelay: selfTimerDelay) else { return }
            try handleScreenshot(captured, destination: destination)
        } catch {
            present(error)
        }
    }

    /// A screenshot plus where it was on screen (AppKit global coordinates), used to place pins.
    private struct Screenshot {
        let captured: CapturedImage
        let screenRect: CGRect?
    }

    private func captureImage(_ mode: CaptureMode, selfTimerDelay: Int = 0) async throws -> Screenshot? {
        switch mode {
        case .fullscreen:
            guard let screen = NSScreen.underMouse, let displayID = screen.displayID else { throw CaptureError.displayNotFound }
            return Screenshot(captured: try await screenshots.captureDisplay(displayID), screenRect: screen.frame)

        case .previousArea:
            if let selection = lastAreaSelection {
                return try await captureSelection(selection, selfTimerDelay: selfTimerDelay)
            }
            return try await captureImage(.area, selfTimerDelay: selfTimerDelay)

        case .area:
            // Freeze the screen before the overlay activates OpenSnap, which makes other apps close
            // their menus and popovers. The self-timer captures after its countdown instead.
            var frozen: FrozenScreens?
            if selfTimerDelay == 0 { frozen = try? await screenshots.freezeScreens() }
            guard let selection = await SelectionOverlay().selectArea(over: frozen) else { return nil }
            lastAreaSelection = selection
            if let captured = frozen?.crop(selection) {
                return Screenshot(captured: captured, screenRect: selection.globalRect)
            }
            return try await captureSelection(selection, selfTimerDelay: selfTimerDelay)

        case .scrolling:
            // No frozen screen here: the capture has to see the content move.
            guard let selection = await SelectionOverlay().selectArea() else { return nil }
            guard let captured = try await ScrollingCapture(selection: selection).run() else { return nil }
            return Screenshot(captured: captured, screenRect: nil)

        case .window:
            let candidates = WindowList.onScreenWindows()
            guard let window = await SelectionOverlay().selectWindow(from: candidates) else { return nil }
            return Screenshot(captured: try await screenshots.captureWindow(window.windowID), screenRect: window.frame)
        }
    }

    private func captureSelection(_ selection: ScreenSelection, selfTimerDelay: Int) async throws -> Screenshot? {
        if selfTimerDelay > 0 {
            let countdown = SelfTimerCountdown()
            selfTimer = countdown
            defer { selfTimer = nil }
            guard await countdown.run(seconds: selfTimerDelay, around: selection.globalRect) else { return nil }
        }
        let captured = try await screenshots.captureDisplay(selection.displayID, sourceRect: selection.displayLocalRect)
        return Screenshot(captured: captured, screenRect: selection.globalRect)
    }

    private func handleScreenshot(_ screenshot: Screenshot, destination: CaptureDestination) throws {
        let prefs = preferences.value
        let captured = screenshot.captured
        let steps = destination.steps(using: prefs.afterCapture)
        if prefs.playsSounds { SystemSound.playCapture() }

        var fileURL: URL?
        if steps.savesToDisk {
            fileURL = try saveImage(captured.image, scale: captured.scale)
        }
        if steps.copiesToClipboard {
            copyToClipboard(captured.image, scale: captured.scale, savedURL: fileURL)
        }
        if steps.opensAnnotator {
            openAnnotator(image: captured.image, scale: captured.scale, fileURL: fileURL)
        }
        if steps.showsQuickAccess {
            showQuickAccess(QuickAccessItem(kind: .screenshot, thumbnail: captured.image, scale: captured.scale, fileURL: fileURL))
        }
        if steps.pinsToScreen {
            pin(image: captured.image, scale: captured.scale, anchor: screenshot.screenRect)
        }
    }

    // MARK: - Pinned screenshots

    func pin(image: CGImage, scale: CGFloat, anchor: CGRect?) {
        pins.pin(
            image: image,
            scale: scale,
            anchor: anchor,
            actions: PinnedImageActions(
                copy: { [weak self] image, scale in self?.copyToClipboard(image, scale: scale, savedURL: nil) },
                save: { [weak self] image, scale in self?.saveAndReveal(image, scale: scale) },
                annotate: { [weak self] image, scale in self?.openAnnotator(image: image, scale: scale, fileURL: nil) }
            )
        )
    }

    func closeAllPins() {
        pins.closeAll()
    }

    private func saveAndReveal(_ image: CGImage, scale: CGFloat) {
        do {
            let url = try saveImage(image, scale: scale)
            Finder.reveal([url])
        } catch {
            present(error)
        }
    }

    @discardableResult
    private func saveImage(_ image: CGImage, scale: CGFloat) throws -> URL {
        let prefs = preferences.value
        let url = newOutputURL(kind: .screenshot, fileExtension: prefs.imageFormat.fileExtension)
        try ImageWriter.write(image, to: url, format: prefs.imageFormat, scale: scale, quality: prefs.imageQuality)
        record(.screenshot, url)
        return url
    }

    /// OCR: select an area and copy the recognised text.
    func captureText() {
        guard !isBusy, !isRecording else { return }
        Task {
            guard ensureScreenRecordingPermission() else { return }
            isBusy = true
            defer { isBusy = false }
            do {
                let frozen = try? await screenshots.freezeScreens()
                guard let selection = await SelectionOverlay().selectArea(over: frozen) else { return }
                let captured: CapturedImage
                if let image = frozen?.crop(selection) {
                    captured = image
                } else {
                    captured = try await screenshots.captureDisplay(selection.displayID, sourceRect: selection.displayLocalRect)
                }
                let text = try await TextRecognizer.recognizeText(in: captured.image)
                if text.isEmpty {
                    NSSound.beep()
                } else {
                    Pasteboard.copy(string: text)
                    if preferences.value.playsSounds { SystemSound.playCapture() }
                }
            } catch {
                present(error)
            }
        }
    }

    // MARK: - Recording

    enum RecordingScope {
        case area
        case fullscreen
    }

    private struct ActiveRecording {
        let recorder: ScreenRecorder
        let target: RecordingTarget
        let configuration: RecordingConfiguration
        let hud: RecordingHUD
        let keystrokes: KeystrokeOverlay?
    }

    func toggleRecording(_ scope: RecordingScope = .area) {
        if isRecording {
            stopRecording()
        } else {
            startRecording(scope)
        }
    }

    private func startRecording(_ scope: RecordingScope) {
        guard !isBusy else { return }
        Task {
            guard ensureScreenRecordingPermission() else { return }
            isBusy = true
            defer { isBusy = false }

            let target: RecordingTarget
            var configuration: RecordingConfiguration
            let area: CGRect?
            let screenFrame: CGRect
            switch scope {
            case .area:
                let picker = RecordingAreaPicker(configuration: preferences.value.recording)
                guard let choice = await picker.pick() else { return }
                rememberRecordingOptions(choice.configuration)
                target = RecordingTarget(displayID: choice.selection.displayID, sourceRect: choice.selection.displayLocalRect)
                configuration = choice.configuration
                area = choice.selection.globalRect
                screenFrame = choice.selection.screenFrame
            case .fullscreen:
                guard let screen = NSScreen.underMouse, let displayID = screen.displayID else { return }
                target = RecordingTarget(displayID: displayID)
                configuration = preferences.value.recording
                area = nil
                screenFrame = screen.frame
            }

            if configuration.capturesMicrophone {
                configuration.capturesMicrophone = await Permissions.requestMicrophoneAccess()
            }

            // The overlay has to be on screen before the recorder starts, so the content filter
            // can include it in the video.
            var keystrokes: KeystrokeOverlay?
            if configuration.showsKeystrokes, ensureInputMonitoringPermission() {
                let overlay = KeystrokeOverlay(area: area ?? screenFrame, filter: configuration.keystrokeFilter)
                if overlay.show() { keystrokes = overlay }
            }

            let hud = RecordingHUD(area: area, screenFrame: screenFrame, actions: RecordingHUD.Actions(
                stop: { [weak self] in self?.stopRecording() },
                togglePause: { [weak self] in self?.togglePauseRecording() },
                restart: { [weak self] in self?.restartRecording() },
                discard: { [weak self] in self?.discardRecording() }
            ))
            do {
                let recorder = try await startRecorder(target: target, configuration: configuration, keystrokes: keystrokes)
                activeRecording = ActiveRecording(
                    recorder: recorder, target: target, configuration: configuration, hud: hud, keystrokes: keystrokes
                )
                isRecording = true
                isRecordingPaused = false
                hud.show()
            } catch {
                keystrokes?.close()
                present(error)
            }
        }
    }

    /// The picker's toggles (audio, cursor, frame rates) become the defaults for next time. The
    /// format stays as set in Settings, since the picker chooses it per recording.
    private func rememberRecordingOptions(_ configuration: RecordingConfiguration) {
        var saved = configuration
        saved.format = preferences.value.recording.format
        preferences.value.recording = saved
    }

    private func startRecorder(
        target: RecordingTarget,
        configuration: RecordingConfiguration,
        keystrokes: KeystrokeOverlay?
    ) async throws -> ScreenRecorder {
        let recorder = ScreenRecorder(configuration: configuration)
        if let windowID = keystrokes?.windowID { recorder.includedWindowIDs = [windowID] }
        let recorderID = ObjectIdentifier(recorder)
        recorder.onStreamStopped = { [weak self] error in
            Task { @MainActor in self?.recordingStoppedUnexpectedly(error, recorderID: recorderID) }
        }
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenSnap-\(UUID().uuidString)")
            .appendingPathExtension("mp4")
        try await recorder.start(target: target, outputURL: tempURL)
        return recorder
    }

    func stopRecording() {
        guard let active = activeRecording, !isBusy else { return }
        endActiveRecording()
        Task {
            isBusy = true
            defer { isBusy = false }
            do {
                let tempURL = try await active.recorder.stop()
                try await finishRecording(tempURL, configuration: active.recorder.configuration)
            } catch {
                present(error)
            }
        }
    }

    func togglePauseRecording() {
        guard let active = activeRecording, !isBusy else { return }
        if isRecordingPaused {
            active.recorder.resume()
        } else {
            active.recorder.pause()
        }
        isRecordingPaused.toggle()
        active.hud.setPaused(isRecordingPaused)
    }

    /// Throws away what was recorded so far and starts again on the same area.
    func restartRecording() {
        guard let active = activeRecording, !isBusy else { return }
        isBusy = true
        Task {
            defer { isBusy = false }
            await active.recorder.cancel()
            do {
                let recorder = try await startRecorder(
                    target: active.target, configuration: active.configuration, keystrokes: active.keystrokes
                )
                activeRecording = ActiveRecording(
                    recorder: recorder, target: active.target, configuration: active.configuration,
                    hud: active.hud, keystrokes: active.keystrokes
                )
                isRecordingPaused = false
                active.hud.resetTimer()
            } catch {
                endActiveRecording()
                present(error)
            }
        }
    }

    /// Stops recording without saving anything.
    func discardRecording() {
        guard let active = activeRecording, !isBusy else { return }
        endActiveRecording()
        Task { await active.recorder.cancel() }
    }

    private func endActiveRecording() {
        activeRecording?.hud.close()
        activeRecording?.keystrokes?.close()
        activeRecording = nil
        isRecording = false
        isRecordingPaused = false
    }

    private func finishRecording(_ tempURL: URL, configuration: RecordingConfiguration) async throws {
        let prefs = preferences.value
        let finalURL: URL
        switch configuration.format {
        case .mp4:
            finalURL = newOutputURL(kind: .video, fileExtension: VideoFormat.mp4.fileExtension)
            try FileManager.default.createDirectory(at: finalURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: tempURL, to: finalURL)
        case .gif:
            finalURL = newOutputURL(kind: .gif, fileExtension: VideoFormat.gif.fileExtension)
            defer { try? FileManager.default.removeItem(at: tempURL) }
            try await GIFExporter.export(
                videoURL: tempURL,
                to: finalURL,
                framesPerSecond: configuration.gifFramesPerSecond,
                maxPixelWidth: configuration.gifMaxPixelWidth
            )
        }
        record(configuration.format.captureKind, finalURL)

        if prefs.playsSounds { SystemSound.playCapture() }
        if prefs.afterCapture.copiesToClipboard { Pasteboard.copy(fileURL: finalURL) }
        if configuration.format == .mp4, prefs.afterCapture.opensVideoEditor {
            openVideoEditor(fileURL: finalURL)
        } else if prefs.afterCapture.showsQuickAccess {
            await showQuickAccessForRecording(finalURL, kind: configuration.format.captureKind)
        }
    }

    private func showQuickAccessForRecording(_ fileURL: URL, kind: CaptureKind) async {
        let preview = try? await CaptureMediaLoader.loadPreview(for: fileURL, kind: kind)
        showQuickAccess(QuickAccessItem(
            kind: kind,
            thumbnail: preview?.image,
            scale: preview?.scale ?? 1,
            fileURL: fileURL
        ))
    }

    /// Opens a video in the editor (trim, resize, re-encode). Saving overwrites the file.
    func openVideoEditor(fileURL: URL) {
        quickAccess.close()
        if let open = videoEditors.first(where: { $0.videoURL == fileURL }) {
            open.present()
            return
        }
        let controller = VideoEditorWindowController(
            videoURL: fileURL,
            onSaved: { [weak self] url in
                guard let self else { return }
                refreshRecentCaptureThumbnails()
                guard preferences.value.afterCapture.showsQuickAccess else { return }
                Task { await self.showQuickAccessForRecording(url, kind: .video) }
            },
            onClose: { [weak self] controller in
                self?.videoEditors.removeAll { $0 === controller }
            }
        )
        videoEditors.append(controller)
        controller.present()
    }

    private func recordingStoppedUnexpectedly(_ error: Error, recorderID: ObjectIdentifier) {
        // A recorder replaced by Restart may still report; only the current one matters.
        guard let active = activeRecording, ObjectIdentifier(active.recorder) == recorderID else { return }
        stopRecording()
        present(error)
    }

    // MARK: - Quick Access & editor

    private func showQuickAccess(_ item: QuickAccessItem) {
        recentCaptureLoadTask?.cancel()
        recentCaptureLoadTask = nil
        quickAccess.show(
            item,
            autoCloseAfter: preferences.value.quickAccess.autoCloseAfter,
            actions: QuickAccessActions(
                annotate: { [weak self] item in
                    guard let self, let image = item.thumbnail, item.kind == .screenshot else { return }
                    openAnnotator(image: image, scale: item.scale, fileURL: item.fileURL)
                },
                copy: { [weak self] item in
                    if item.kind == .screenshot, let image = item.thumbnail {
                        self?.copyToClipboard(image, scale: item.scale, savedURL: item.fileURL)
                    } else if let url = item.fileURL {
                        Pasteboard.copy(fileURL: url)
                    }
                },
                save: { [weak self] item in
                    guard let self else { return }
                    if let url = item.fileURL {
                        Finder.reveal([url])
                    } else if let image = item.thumbnail {
                        saveAndReveal(image, scale: item.scale)
                    }
                },
                pin: { [weak self] item in
                    guard let self, let image = item.thumbnail, item.kind == .screenshot else { return }
                    pin(image: image, scale: item.scale, anchor: nil)
                },
                editVideo: { [weak self] item in
                    guard let self, let url = item.fileURL, item.kind == .video else { return }
                    openVideoEditor(fileURL: url)
                }
            )
        )
    }

    /// Opens the editor. `fileURL` is the file the capture was saved to, if any; Save & Exit
    /// overwrites it.
    func openAnnotator(image: CGImage, scale: CGFloat, fileURL: URL?) {
        quickAccess.close()
        let prefs = preferences.value
        let controller = AnnotationEditorWindowController(
            image: image,
            scale: scale,
            saveOptions: AnnotationEditorSaveOptions(
                fileURL: fileURL,
                directory: prefs.resolvedSaveDirectory,
                fileName: fileURL?.deletingPathExtension().lastPathComponent
                    ?? prefs.fileNameTemplate.fileName(for: Date(), kind: .screenshot),
                format: prefs.imageFormat,
                quality: prefs.imageQuality
            ),
            backgroundLibrary: prefs.background,
            onBackgroundLibraryChanged: { [weak self] library in
                self?.preferences.value.background = library
            },
            annotationPreferences: prefs.annotation,
            onAnnotationPreferencesChanged: { [weak self] annotation in
                self?.preferences.value.annotation = annotation
            },
            onCopy: { [weak self] image, scale in
                // The annotated image differs from any saved file, so it always gets its own temp file.
                self?.copyToClipboard(image, scale: scale, savedURL: nil)
            },
            onSaved: { [weak self] url in
                self?.record(.screenshot, url)
            },
            onClose: { [weak self] controller in
                self?.editors.removeAll { $0 === controller }
            }
        )
        editors.append(controller)
        controller.present()
    }

    /// Opens an existing image file in the annotation editor.
    func openAnnotator(fileURL: URL) {
        guard let preview = try? CaptureMediaLoader.loadImage(at: fileURL) else {
            NSSound.beep()
            return
        }
        openAnnotator(image: preview.image, scale: preview.scale, fileURL: fileURL)
    }

    /// Editor windows get a Dock icon and a ⌘-Tab entry so they are easy to get back to.
    private func updateDockIcon() {
        let hasEditors = !editors.isEmpty || !videoEditors.isEmpty
        if hasEditors {
            DockIcon.setVisible(true)
        } else {
            // Wait until the closing window is gone, so the Dock icon doesn't outlive it.
            DispatchQueue.main.async { [weak self] in
                guard let self, editors.isEmpty, videoEditors.isEmpty else { return }
                DockIcon.setVisible(false)
            }
        }
    }

    // MARK: - Clipboard

    /// Copies an image, plus a file path for apps that can only paste text (see `Pasteboard.copy`).
    /// Uses the saved file when there is one, otherwise writes a temporary PNG.
    private func copyToClipboard(_ image: CGImage, scale: CGFloat, savedURL: URL?) {
        guard preferences.value.afterCapture.clipboardIncludesFilePath else {
            Pasteboard.copy(image: image, scale: scale)
            return
        }
        var fileURL = savedURL
        if fileURL == nil {
            do {
                fileURL = try writeClipboardFile(image, scale: scale)
            } catch {
                // Still copy the image; only the path is missing.
            }
        }
        Pasteboard.copy(image: image, scale: scale, fileURL: fileURL)
    }

    /// Temporary PNGs for pasting into terminals. They live in the per-user temp directory, which macOS
    /// cleans up on its own, and are not added to the capture history.
    private func writeClipboardFile(_ image: CGImage, scale: CGFloat) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("OpenSnap", isDirectory: true)
        let url = OutputLocation.uniqueURL(
            in: directory,
            baseName: preferences.value.fileNameTemplate.fileName(for: Date(), kind: .screenshot),
            fileExtension: ImageFormat.png.fileExtension
        )
        try ImageWriter.write(image, to: url, format: .png, scale: scale)
        return url
    }

    // MARK: - History

    /// Loads a saved capture from history asynchronously and presents it in the Quick Access overlay.
    func openRecentCapture(_ record: CaptureRecord) {
        recentCaptureLoadTask?.cancel()
        recentCaptureLoadTask = Task { [weak self] in
            do {
                let preview = try await CaptureMediaLoader.loadPreview(for: record.fileURL, kind: record.kind)
                guard !Task.isCancelled, let self else { return }
                recentCaptureLoadTask = nil
                showQuickAccess(QuickAccessItem(
                    kind: record.kind,
                    thumbnail: preview.image,
                    scale: preview.scale,
                    fileURL: record.fileURL
                ))
            } catch is CancellationError {
                return
            } catch let error as CaptureMediaError {
                guard !Task.isCancelled, let self else { return }
                recentCaptureLoadTask = nil
                if case .fileMissing = error {
                    removeHistoryRecord(record)
                }
                present(error)
            } catch {
                guard !Task.isCancelled, let self else { return }
                recentCaptureLoadTask = nil
                present(error)
            }
        }
    }

    func clearHistory() {
        recentCaptureLoadTask?.cancel()
        recentCaptureLoadTask = nil
        thumbnailRefreshTask?.cancel()
        thumbnailRefreshTask = nil
        history.clear()
        recentCaptures = history.records
        recentCaptureThumbnails.removeAll()
        Task { await thumbnailCache.clear() }
    }

    private func record(_ kind: CaptureKind, _ url: URL) {
        history.limit = preferences.value.historyLimit
        history.add(CaptureRecord(kind: kind, fileURL: url))
        recentCaptures = history.records
        refreshRecentCaptureThumbnails()
    }

    private func removeHistoryRecord(_ record: CaptureRecord) {
        history.remove(id: record.id)
        recentCaptures = history.records
        recentCaptureThumbnails.removeValue(forKey: record.id)
        let url = record.fileURL
        Task { await thumbnailCache.invalidate(fileURL: url) }
        refreshRecentCaptureThumbnails()
    }

    private func refreshRecentCaptureThumbnails() {
        thumbnailRefreshTask?.cancel()
        let visibleRecords = Array(recentCaptures.prefix(Self.recentCapturesMenuLimit))
        let visibleIDs = Set(visibleRecords.map(\.id))
        recentCaptureThumbnails = recentCaptureThumbnails.filter { visibleIDs.contains($0.key) }
        guard !visibleRecords.isEmpty else { return }

        thumbnailRefreshTask = Task { [weak self, thumbnailCache] in
            await withTaskGroup(of: (UUID, CGImage?).self) { group in
                for record in visibleRecords {
                    group.addTask {
                        guard !Task.isCancelled else { return (record.id, nil) }
                        let cgImage = await thumbnailCache.thumbnail(for: record.fileURL, kind: record.kind)
                        return (record.id, cgImage)
                    }
                }
                for await (id, cgImage) in group {
                    guard !Task.isCancelled, let self else {
                        group.cancelAll()
                        return
                    }
                    if let cgImage {
                        let image = NSImage(cgImage: cgImage, size: Self.menuThumbnailPointSize)
                        image.isTemplate = false
                        self.recentCaptureThumbnails[id] = image
                    } else {
                        self.recentCaptureThumbnails.removeValue(forKey: id)
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func newOutputURL(kind: CaptureKind, fileExtension: String) -> URL {
        let prefs = preferences.value
        return OutputLocation.uniqueURL(
            in: prefs.resolvedSaveDirectory,
            baseName: prefs.fileNameTemplate.fileName(for: Date(), kind: kind),
            fileExtension: fileExtension
        )
    }

    private func ensureScreenRecordingPermission() -> Bool {
        if Permissions.hasScreenRecordingAccess { return true }
        let alert = NSAlert()
        alert.messageText = "Screen Recording permission needed"
        alert.informativeText = """
        OpenSnap needs Screen Recording permission to capture your screen. \
        Enable OpenSnap in System Settings › Privacy & Security › Screen & System Audio Recording, then relaunch OpenSnap.
        """
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            Permissions.openScreenRecordingSettings()
        }
        return false
    }

    /// Keystrokes need Input Monitoring. Without it the recording goes ahead without them.
    private func ensureInputMonitoringPermission() -> Bool {
        if Permissions.hasInputMonitoringAccess { return true }
        let askedKey = "requestedInputMonitoringAccess"
        let askedBefore = UserDefaults.standard.bool(forKey: askedKey)
        UserDefaults.standard.set(true, forKey: askedKey)
        if Permissions.requestInputMonitoringAccess() { return true }
        // The first time, macOS shows its own prompt; don't stack a second dialog on top of it.
        guard askedBefore else { return false }

        let alert = NSAlert()
        alert.messageText = "Input Monitoring permission needed"
        alert.informativeText = """
        To show keystrokes in recordings, enable OpenSnap in System Settings › Privacy & Security › \
        Input Monitoring. This recording will start without keystrokes.
        """
        alert.addButton(withTitle: "Record Without Keystrokes")
        alert.addButton(withTitle: "Open System Settings")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn {
            Permissions.openInputMonitoringSettings()
        }
        return false
    }

    private func present(_ error: Error) {
        let alert = NSAlert(error: error)
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
