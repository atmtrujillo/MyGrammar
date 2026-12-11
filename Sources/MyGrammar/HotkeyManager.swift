import Carbon
import os

/// Registers and manages the system-wide Cmd+Shift+G global hotkey via Carbon's RegisterEventHotKey.
@MainActor
final class HotkeyManager {
    private static let logger = Logger(subsystem: "com.mygrammar.app", category: "HotkeyManager")
    private static let hotKeySignature: OSType = fourCharCode("MYGR")
    private static let hotKeyIdentifier: UInt32 = 1

    nonisolated(unsafe) private var hotKeyRef: EventHotKeyRef?
    nonisolated(unsafe) private var eventHandlerRef: EventHandlerRef?
    private let onTrigger: @MainActor () -> Void

    init(onTrigger: @escaping @MainActor () -> Void) {
        self.onTrigger = onTrigger
    }

    deinit {
        unregisterSync()
    }

    @discardableResult
    func register() -> Bool {
        unregisterSync()

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else {
                    return OSStatus(eventNotHandledErr)
                }

                var hotKeyID = EventHotKeyID()
                let paramStatus = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )

                guard paramStatus == noErr,
                      hotKeyID.signature == HotkeyManager.hotKeySignature,
                      hotKeyID.id == HotkeyManager.hotKeyIdentifier
                else {
                    return OSStatus(eventNotHandledErr)
                }

                let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in
                    manager.handleHotKeyTriggered()
                }
                return noErr
            },
            1,
            &eventType,
            selfPointer,
            &eventHandlerRef
        )

        guard installStatus == noErr else {
            Self.logger.error("Failed to install Carbon event handler (OSStatus: \(installStatus))")
            return false
        }

        let hotKeyID = EventHotKeyID(
            signature: Self.hotKeySignature,
            id: Self.hotKeyIdentifier
        )

        let registerStatus = RegisterEventHotKey(
            UInt32(kVK_ANSI_G),
            UInt32(cmdKey | shiftKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        guard registerStatus == noErr else {
            Self.logger.error("Failed to register Cmd+Shift+G hotkey (OSStatus: \(registerStatus))")
            unregisterSync()
            return false
        }

        Self.logger.info("Registered global hotkey Cmd+Shift+G")
        return true
    }

    func unregister() {
        unregisterSync()
    }

    private func handleHotKeyTriggered() {
        onTrigger()
    }

    nonisolated private func unregisterSync() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    private static func fourCharCode(_ string: String) -> OSType {
        var result: OSType = 0
        for byte in string.utf8.prefix(4) {
            result = (result << 8) | OSType(byte)
        }
        return result
    }
}
