import AppKit
import OpenSnapCore
import SwiftUI
import UniformTypeIdentifiers

struct MenuBarLabel: View {
    let coordinator: AppCoordinator

    var body: some View {
        Image(systemName: coordinator.isRecordingPaused ? "pause.circle.fill"
            : coordinator.isRecording ? "record.circle.fill" : "camera.viewfinder")
    }
}

/// The menu bar dropdown. Rendered as a native NSMenu (MenuBarExtra's default `.menu` style).
struct MenuBarContent: View {
    let coordinator: AppCoordinator
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        if coordinator.isRecording {
            Button("Stop Recording") { coordinator.stopRecording() }
            Button(coordinator.isRecordingPaused ? "Resume Recording" : "Pause Recording") {
                coordinator.togglePauseRecording()
            }
            Button("Restart Recording") { coordinator.restartRecording() }
            Button("Discard Recording") { coordinator.discardRecording() }
            Divider()
        }

        Group {
            Button(CaptureMode.area.title) { coordinator.capture(.area) }
            Button(CaptureMode.previousArea.title) { coordinator.capture(.previousArea) }
            Button(CaptureMode.window.title) { coordinator.capture(.window) }
            Button(CaptureMode.fullscreen.title) { coordinator.capture(.fullscreen) }
            Button(CaptureMode.scrolling.title) { coordinator.capture(.scrolling) }
            Button("Self-Timer") { coordinator.captureWithSelfTimer() }
            Button("Capture Area & Pin to the Screen") { coordinator.capture(.area, destination: .pin) }
            Button("Capture Text") { coordinator.captureText() }
        }
        .disabled(coordinator.isRecording)

        if coordinator.pinnedImageCount > 0 {
            Button("Close All Pinned Screenshots") { coordinator.closeAllPins() }
        }

        Divider()

        Group {
            Button("Record Area") { coordinator.toggleRecording(.area) }
            Button("Record Fullscreen") { coordinator.toggleRecording(.fullscreen) }
        }
        .disabled(coordinator.isRecording)

        Divider()

        Menu("Recent Captures") {
            if coordinator.recentCaptures.isEmpty {
                Text("No captures yet")
            } else {
                ForEach(coordinator.recentCaptures.prefix(10)) { record in
                    Button(record.fileURL.lastPathComponent) { coordinator.reveal(record) }
                }
                Divider()
                Button("Clear History") { coordinator.clearHistory() }
            }
        }

        Button("Open Image in Annotator…") { openImageFile() }
        Button("Open Video in Editor…") { openVideoFile() }

        Divider()

        Button("Settings…") {
            NSApp.activate(ignoringOtherApps: true)
            openSettings()
        }
        .keyboardShortcut(",")

        Button("Quit OpenSnap") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func openVideoFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie]
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            coordinator.openVideoEditor(fileURL: url)
        }
    }

    private func openImageFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            coordinator.openAnnotator(fileURL: url)
        }
    }
}
