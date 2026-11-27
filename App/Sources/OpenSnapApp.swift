import SwiftUI

@main
struct OpenSnapApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent(coordinator: appDelegate.coordinator)
        } label: {
            MenuBarLabel(coordinator: appDelegate.coordinator)
        }

        Settings {
            SettingsView(preferences: appDelegate.coordinator.preferences)
        }
    }
}
