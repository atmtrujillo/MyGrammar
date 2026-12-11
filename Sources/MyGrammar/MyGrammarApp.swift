import AppKit
import SwiftUI

@main
struct MyGrammarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let appState = AppState.shared

    var body: some Scene {
        MenuBarExtra {
            Text(appState.statusMessage)
            Text("Model: \(appState.selectedModel.shortName)")

            Divider()

            if appState.isAccessibilityGranted {
                Text("Accessibility: Granted")
            } else {
                Text("Accessibility: Not Granted")
                Button("Open Accessibility Settings...") {
                    AccessibilityManager.openAccessibilitySettings()
                }
                Button("Recheck Permission") {
                    appState.refreshAccessibilityStatus(prompt: false)
                }
            }

            Divider()

            Button("Settings...") {
                SettingsWindowController.shared.show(appState: appState)
            }
            .keyboardShortcut(",")

            Divider()

            Button("Quit MyGrammar") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        } label: {
            Image(systemName: appState.isProcessing ? "ellipsis.circle" : "text.badge.checkmark")
                .accessibilityLabel("MyGrammar")
        }
        .menuBarExtraStyle(.menu)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        SettingsWindowController.installStandardEditMenuIfNeeded()
        AppState.shared.start()
    }
}
