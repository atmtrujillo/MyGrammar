import Carbon
import CoreGraphics

/// Synthesizes system-wide Cmd+C and Cmd+V keystrokes using CGEvent.
enum KeyEventSimulator {
    static func simulateCopy() {
        postCommandKey(CGKeyCode(kVK_ANSI_C))
    }

    static func simulatePaste() {
        postCommandKey(CGKeyCode(kVK_ANSI_V))
    }

    private static func postCommandKey(_ keyCode: CGKeyCode) {
        // Use a private event source so physically held modifiers (e.g., Shift from Cmd+Shift+G)
        // do not bleed into our synthesized Cmd+C or Cmd+V events.
        guard let source = CGEventSource(stateID: .privateState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else {
            return
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}
