import AppKit
import OpenSnapCore
import OpenSnapPlatform
import SwiftUI
import UniformTypeIdentifiers

/// Where and how the editor saves.
public struct AnnotationEditorSaveOptions {
    /// The file the capture already lives in. Save & Exit overwrites it; when `nil`, Save & Exit
    /// writes a new file to `directory`.
    public var fileURL: URL?
    public var directory: URL
    /// File name without extension, used for new files, Save As and drag-out.
    public var fileName: String
    public var format: ImageFormat
    public var quality: Double

    public init(fileURL: URL?, directory: URL, fileName: String, format: ImageFormat, quality: Double) {
        self.fileURL = fileURL
        self.directory = directory
        self.fileName = fileName
        self.format = format
        self.quality = quality
    }
}

/// Hosts `AnnotationEditorView` in a titled window whose title bar holds the tools.
@MainActor
public final class AnnotationEditorWindowController: NSWindowController, NSWindowDelegate {
    public let model: AnnotationEditorModel
    private var saveOptions: AnnotationEditorSaveOptions
    private let onCopy: (CGImage, CGFloat) -> Void
    private let onSaved: (URL) -> Void
    private let onClose: (AnnotationEditorWindowController) -> Void

    /// - Parameters:
    ///   - onCopy: Copies the rendered image (the app decides what else goes on the clipboard).
    ///   - onSaved: Called with every file the editor writes, e.g. to add it to the capture history.
    public init(
        image: CGImage,
        scale: CGFloat,
        title: String = "Annotate",
        saveOptions: AnnotationEditorSaveOptions,
        backgroundLibrary: BackgroundLibrary = BackgroundLibrary(),
        onBackgroundLibraryChanged: @escaping (BackgroundLibrary) -> Void = { _ in },
        annotationPreferences: AnnotationPreferences = AnnotationPreferences(),
        onAnnotationPreferencesChanged: @escaping (AnnotationPreferences) -> Void = { _ in },
        onCopy: @escaping (CGImage, CGFloat) -> Void,
        onSaved: @escaping (URL) -> Void,
        onClose: @escaping (AnnotationEditorWindowController) -> Void
    ) {
        let model = AnnotationEditorModel(
            image: image,
            scale: scale,
            backgroundLibrary: backgroundLibrary,
            annotationPreferences: annotationPreferences
        )
        model.onLibraryChanged = onBackgroundLibraryChanged
        model.onAnnotationPreferencesChanged = onAnnotationPreferencesChanged
        self.model = model
        self.saveOptions = saveOptions
        self.onCopy = onCopy
        self.onSaved = onSaved
        self.onClose = onClose

        let window = AnnotationEditorWindow(
            contentRect: Self.initialFrame(for: image, scale: scale),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 760, height: 420)
        window.center()
        super.init(window: window)
        window.delegate = self
        window.onKeyDown = { [weak self] event in
            self?.handleKeyDown(event) ?? false
        }

        let view = AnnotationEditorView(
            model: model,
            actions: AnnotationEditorActions(
                addImage: { [weak self] in self?.chooseImages() },
                copy: { [weak self] in self?.copy() },
                saveAs: { [weak self] in self?.saveAs() },
                saveAndExit: { [weak self] in self?.saveAndExit() },
                share: { [weak self] anchor in self?.share(from: anchor) },
                dragItem: { [weak self] in self?.dragItem() ?? NSItemProvider() },
                pin: { [weak self] in self?.pin() }
            )
        )
        let hostingView = NSHostingView(rootView: view)
        // Lets the SwiftUI `.toolbar` populate this window's title bar.
        hostingView.sceneBridgingOptions = [.toolbars]
        window.contentView = hostingView
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public func present() {
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: Keyboard shortcuts

    /// Handles single-key tool shortcuts when the canvas is not typing text or dragging.
    func handleKeyDown(_ event: NSEvent) -> Bool {
        guard model.textEdit == nil,
              !model.isDragging,
              let shortcut = AnnotationEditorShortcut.match(
                  characters: event.charactersIgnoringModifiers,
                  modifiers: event.modifierFlags
              )
        else { return false }
        if !event.isARepeat {
            perform(shortcut)
        }
        return true
    }

    private func perform(_ shortcut: AnnotationEditorShortcut) {
        switch shortcut {
        case let .tool(tool):
            model.choose(tool)
        case .addImage:
            chooseImages()
        case .toggleBackground:
            model.setBackgroundPanelShown(!model.isBackgroundPanelShown)
        }
    }

    // MARK: Actions

    private func chooseImages() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Add"
        let handleResponse: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                for url in panel.urls { self.model.addImage(contentsOf: url) }
            }
        }
        if let window {
            panel.beginSheetModal(for: window, completionHandler: handleResponse)
        } else {
            panel.begin(completionHandler: handleResponse)
        }
    }

    private func copy() {
        guard let image = model.renderedImage() else { return NSSound.beep() }
        onCopy(image, model.scale)
    }

    /// Saves over the capture's file (or to a new file if it has none) and closes the window.
    public func saveAndExit() {
        guard save() else { return }
        close()
    }

    /// Returns whether the image was saved.
    @discardableResult
    private func save() -> Bool {
        let url = saveOptions.fileURL ?? OutputLocation.uniqueURL(
            in: saveOptions.directory,
            baseName: saveOptions.fileName,
            fileExtension: saveOptions.format.fileExtension
        )
        guard write(to: url) else { return false }
        saveOptions.fileURL = url
        return true
    }

    private func saveAs() {
        guard let window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = ImageFormat.allCases.compactMap { UTType($0.typeIdentifier) }
        panel.allowsOtherFileTypes = false
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let current = saveOptions.fileURL
        panel.directoryURL = current?.deletingLastPathComponent() ?? saveOptions.directory
        panel.nameFieldStringValue = current?.lastPathComponent
            ?? "\(saveOptions.fileName).\(saveOptions.format.fileExtension)"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated {
                guard let self, self.write(to: url) else { return }
                self.saveOptions.fileURL = url
            }
        }
    }

    private func write(to url: URL) -> Bool {
        guard let image = model.renderedImage() else {
            NSSound.beep()
            return false
        }
        let format = ImageFormat(fileExtension: url.pathExtension) ?? saveOptions.format
        do {
            try ImageWriter.write(image, to: url, format: format, scale: model.scale, quality: saveOptions.quality)
        } catch {
            _ = presentError(error)
            return false
        }
        model.markSaved()
        onSaved(url)
        return true
    }

    private func pin() {
        guard let image = model.renderedImage() else { return NSSound.beep() }
        PinnedImageWindow.pin(image, scale: model.scale)
    }

    private func share(from anchor: NSView) {
        guard let url = writeTemporaryFile() else { return NSSound.beep() }
        let picker = NSSharingServicePicker(items: [url])
        picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
    }

    private func dragItem() -> NSItemProvider {
        guard let url = writeTemporaryFile(), let provider = NSItemProvider(contentsOf: url) else { return NSItemProvider() }
        return provider
    }

    /// The rendered image as a PNG in the temporary directory, for share and drag-out. Named like a
    /// saved capture so it arrives in other apps with a sensible name. macOS cleans the folder up.
    private func writeTemporaryFile() -> URL? {
        guard let image = model.renderedImage() else { return nil }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenSnap", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = directory.appendingPathComponent(saveOptions.fileName).appendingPathExtension(ImageFormat.png.fileExtension)
        do {
            try ImageWriter.write(image, to: url, format: .png, scale: model.scale)
            return url
        } catch {
            return nil
        }
    }

    // MARK: Closing

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard model.hasUnsavedChanges else { return true }
        let alert = NSAlert()
        alert.messageText = "Save your changes to this screenshot?"
        alert.informativeText = "Your annotations will be lost if you don't save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertSecondButtonReturn: return true
        default: return false
        }
    }

    public func windowWillClose(_ notification: Notification) {
        onClose(self)
    }

    /// The image at its point size, plus room for the toolbar, capped to 85% of the screen.
    private static func initialFrame(for image: CGImage, scale: CGFloat) -> NSRect {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let pointSize = NSSize(width: CGFloat(image.width) / scale + 48, height: CGFloat(image.height) / scale + 110)
        let maxSize = NSSize(width: visible.width * 0.85, height: visible.height * 0.85)
        let size = NSSize(width: min(max(pointSize.width, 900), maxSize.width), height: min(max(pointSize.height, 480), maxSize.height))
        return NSRect(origin: .zero, size: size)
    }
}

/// Editor window that intercepts unmodified single-key tool shortcuts before AppKit controls beep
/// on them, while leaving text fields, sheets and menus untouched.
private final class AnnotationEditorWindow: NSWindow {
    var onKeyDown: ((NSEvent) -> Bool)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown,
           attachedSheet == nil,
           !isEditingText,
           onKeyDown?(event) == true {
            return
        }
        super.sendEvent(event)
    }

    private var isEditingText: Bool {
        guard let text = firstResponder as? NSText else { return false }
        return text.window === self
    }
}
