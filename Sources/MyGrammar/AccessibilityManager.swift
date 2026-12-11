import AppKit
import ApplicationServices

@MainActor
enum AccessibilityManager {
    private static let accessibilitySettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    )

    /// Documented CFString value of `kAXTrustedCheckOptionPrompt` (avoids Swift 6 non-const C global error).
    private static let trustedCheckOptionPromptKey = "AXTrustedCheckOptionPrompt"

    /// Checks whether the current process is trusted for Accessibility APIs.
    /// When `prompt` is true, macOS displays the system prompt directing the user to grant access.
    @discardableResult
    static func checkTrust(prompt: Bool) -> Bool {
        let options = [trustedCheckOptionPromptKey: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// Opens macOS System Settings directly to Privacy & Security -> Accessibility.
    static func openAccessibilitySettings() {
        guard let url = accessibilitySettingsURL else { return }
        NSWorkspace.shared.open(url)
    }
}
