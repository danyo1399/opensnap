import AppKit
import KeyboardShortcuts
import OpenSnapCore
import OpenSnapPlatform
import SwiftUI

struct SettingsView: View {
    @ObservedObject var preferences: PreferencesModel

    var body: some View {
        TabView {
            GeneralSettingsView(preferences: preferences)
                .tabItem { Label("General", systemImage: "gearshape") }
            ShortcutsSettingsView()
                .tabItem { Label("Shortcuts", systemImage: "keyboard") }
            RecordingSettingsView(preferences: preferences)
                .tabItem { Label("Recording", systemImage: "record.circle") }
        }
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - General

private struct GeneralSettingsView: View {
    @ObservedObject var preferences: PreferencesModel
    @State private var launchAtLogin = LaunchAtLogin.isEnabled

    var body: some View {
        Form {
            Section("Output") {
                LabeledContent("Save to") {
                    HStack {
                        Text(preferences.value.resolvedSaveDirectory.path(percentEncoded: false))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("Choose…", action: chooseSaveDirectory)
                    }
                }
                Picker("Image format", selection: $preferences.value.imageFormat) {
                    ForEach(ImageFormat.allCases, id: \.self) { Text($0.rawValue.uppercased()).tag($0) }
                }
                TextField("File name", text: $preferences.value.fileNameTemplate.pattern)
                Text("Tokens: {kind} {date} {time} {timestamp}")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("After capture") {
                Toggle("Show Quick Access overlay", isOn: $preferences.value.afterCapture.showsQuickAccess)
                Toggle("Copy to clipboard", isOn: $preferences.value.afterCapture.copiesToClipboard)
                Toggle("Include file path when copying", isOn: $preferences.value.afterCapture.clipboardIncludesFilePath)
                    .help("Lets terminals and TUI apps paste the screenshot's path. Image-aware apps still receive the image.")
                Toggle("Save to disk", isOn: $preferences.value.afterCapture.savesToDisk)
                Toggle("Open annotation editor", isOn: $preferences.value.afterCapture.opensAnnotator)
                Picker("Close Quick Access after", selection: $preferences.value.quickAccess.autoCloseAfter) {
                    Text("5 seconds").tag(5.0)
                    Text("10 seconds").tag(10.0)
                    Text("30 seconds").tag(30.0)
                    Text("Never").tag(0.0)
                }
            }

            Section("Self-timer") {
                Picker("Countdown", selection: $preferences.value.selfTimerSeconds) {
                    ForEach(SelfTimer.supportedDelays, id: \.self) { Text("\($0) seconds").tag($0) }
                }
            }

            Section("System") {
                Toggle("Play sounds", isOn: $preferences.value.playsSounds)
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        do {
                            try LaunchAtLogin.setEnabled(enabled)
                        } catch {
                            launchAtLogin = LaunchAtLogin.isEnabled
                        }
                    }
                LabeledContent("Screen Recording") {
                    if Permissions.hasScreenRecordingAccess {
                        Label("Granted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Open System Settings") { Permissions.openScreenRecordingSettings() }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func chooseSaveDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = preferences.value.resolvedSaveDirectory
        if panel.runModal() == .OK, let url = panel.url {
            preferences.value.saveDirectory = url
        }
    }
}

// MARK: - Shortcuts

private struct ShortcutsSettingsView: View {
    var body: some View {
        Form {
            Section {
                ForEach(GlobalShortcuts.all) { shortcut in
                    KeyboardShortcuts.Recorder(shortcut.title, name: shortcut.name)
                }
            } footer: {
                Text("To use ⇧⌘3 / ⇧⌘4 / ⇧⌘5 instead, first turn off the built-in shortcuts in System Settings › Keyboard › Keyboard Shortcuts › Screenshots.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Recording

private struct RecordingSettingsView: View {
    @ObservedObject var preferences: PreferencesModel

    var body: some View {
        Form {
            Section("Video") {
                Picker("Format", selection: $preferences.value.recording.format) {
                    Text("MP4").tag(VideoFormat.mp4)
                    Text("GIF").tag(VideoFormat.gif)
                }
                Picker("Frame rate", selection: $preferences.value.recording.framesPerSecond) {
                    ForEach(RecordingConfiguration.supportedFrameRates, id: \.self) { Text("\($0) fps").tag($0) }
                }
                Toggle("Show cursor", isOn: $preferences.value.recording.showsCursor)
                Toggle("Open video editor after recording", isOn: $preferences.value.afterCapture.opensVideoEditor)
                    .help("Trim, resize or re-encode each MP4 recording before sharing it. Otherwise use Edit Video in Quick Access.")
            }

            Section {
                Toggle("Show keystrokes", isOn: $preferences.value.recording.showsKeystrokes)
                Picker("Show", selection: $preferences.value.recording.keystrokeFilter) {
                    ForEach(KeystrokeFilter.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .disabled(!preferences.value.recording.showsKeystrokes)
                if preferences.value.recording.showsKeystrokes {
                    LabeledContent("Input Monitoring") {
                        if Permissions.hasInputMonitoringAccess {
                            Label("Granted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Button("Open System Settings") {
                                Permissions.requestInputMonitoringAccess()
                                Permissions.openInputMonitoringSettings()
                            }
                        }
                    }
                }
            } header: {
                Text("Keystrokes")
            } footer: {
                Text("Pressed keys appear at the bottom of the recording. Keys typed into password fields are never shown.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Audio") {
                Toggle("Record system audio", isOn: $preferences.value.recording.capturesSystemAudio)
                Toggle("Record microphone", isOn: $preferences.value.recording.capturesMicrophone)
                    .disabled(!Self.supportsMicrophoneCapture)
                if !Self.supportsMicrophoneCapture {
                    Text("Microphone recording requires macOS 15 or later.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("GIF") {
                Picker("GIF frame rate", selection: $preferences.value.recording.gifFramesPerSecond) {
                    ForEach(RecordingConfiguration.supportedGIFFrameRates, id: \.self) { Text("\($0) fps").tag($0) }
                }
                Picker("Max width", selection: $preferences.value.recording.gifMaxPixelWidth) {
                    ForEach([640, 960, 1280, 1920], id: \.self) { Text("\($0) px").tag($0) }
                }
            }
        }
        .formStyle(.grouped)
    }

    private static var supportsMicrophoneCapture: Bool {
        if #available(macOS 15.0, *) { return true }
        return false
    }
}
