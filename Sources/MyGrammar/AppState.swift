import AppKit
import Foundation
import Observation
import os

@MainActor
@Observable
final class AppState {
    static let shared = AppState()
    static let readyStatusMessage = "Ready — Press ⌘⇧G"
    static let selectedModelDefaultsKey = "selectedGeminiModel"

    private static let logger = Logger(subsystem: "com.mygrammar.app", category: "AppState")

    // Menu bar status
    var isProcessing: Bool = false
    var statusMessage: String = AppState.readyStatusMessage
    var isAccessibilityGranted: Bool = false

    // Persisted model selection
    var selectedModel: GeminiModel {
        didSet {
            UserDefaults.standard.set(selectedModel.rawValue, forKey: Self.selectedModelDefaultsKey)
        }
    }

    // Tone presets store
    let presetStore: TonePresetStore

    // Floating diff panel session state
    var originalCapturedText: String = ""
    var selectedPresetID: UUID
    var diffViewMode: DiffViewMode = .diff
    var isPanelLoading: Bool = false
    var currentResult: GrammarCorrectionResult?
    var diffSegments: [DiffSegment] = []
    var panelErrorMessage: String?
    var isSummaryExpanded: Bool = true

    var isCurrentResultUnchanged: Bool {
        guard let result = currentResult else { return false }
        return result.correctedText == originalCapturedText
    }

    private let clipboardManager = ClipboardManager()
    private let geminiClient = GeminiClient()
    private let keychain: KeychainHelper
    private let floatingPanelController = FloatingPanelController()

    private var hotkeyManager: HotkeyManager?
    private var accessibilityPollTask: Task<Void, Never>?
    private var activeRequestTask: Task<Void, Never>?
    private var sourceApplication: NSRunningApplication?
    private var hasStarted = false

    init(
        keychain: KeychainHelper = .shared,
        presetStore: TonePresetStore = TonePresetStore()
    ) {
        self.keychain = keychain
        self.presetStore = presetStore
        self.selectedPresetID = presetStore.defaultPreset.id

        if let savedRaw = UserDefaults.standard.string(forKey: Self.selectedModelDefaultsKey) {
            if let model = GeminiModel(rawValue: savedRaw) {
                self.selectedModel = model
            } else if savedRaw == "gemini-2.5-pro" {
                self.selectedModel = .flash
                UserDefaults.standard.set(GeminiModel.flash.rawValue, forKey: Self.selectedModelDefaultsKey)
            } else {
                self.selectedModel = .flashLite
                UserDefaults.standard.set(GeminiModel.flashLite.rawValue, forKey: Self.selectedModelDefaultsKey)
            }
        } else {
            self.selectedModel = .flashLite
        }
    }

    /// Runs once on launch: migrates legacy API key to Keychain, checks Accessibility, and registers Cmd+Shift+G.
    func start() {
        guard !hasStarted else { return }
        hasStarted = true

        keychain.migrateFromUserDefaultsIfNeeded()

        refreshAccessibilityStatus(prompt: true)
        if !isAccessibilityGranted {
            startAccessibilityPolling()
        }

        let manager = HotkeyManager { [weak self] in
            self?.triggerGrammarFix()
        }
        let registered = manager.register()
        self.hotkeyManager = manager

        if !registered {
            statusMessage = "Error: Could not register ⌘⇧G hotkey"
        }
    }

    func refreshAccessibilityStatus(prompt: Bool) {
        let trusted = AccessibilityManager.checkTrust(prompt: prompt)
        isAccessibilityGranted = trusted
        if trusted {
            accessibilityPollTask?.cancel()
            accessibilityPollTask = nil
            if statusMessage == "Accessibility permission required" {
                statusMessage = Self.readyStatusMessage
            }
        }
    }

    func triggerGrammarFix() {
        Task { @MainActor in
            await captureAndShowDiffPanel()
        }
    }

    func selectPreset(at index: Int) {
        guard presetStore.presets.indices.contains(index) else { return }
        selectPreset(presetStore.presets[index])
    }

    func selectPreset(_ preset: TonePreset) {
        guard !originalCapturedText.isEmpty else { return }
        selectedPresetID = preset.id
        runGeminiQuery(for: preset)
    }

    func retryCurrentPreset() {
        let preset = presetStore.preset(for: selectedPresetID)
        runGeminiQuery(for: preset)
    }

    /// Closes the floating panel, re-activates the previously active app if needed, pastes corrected text,
    /// and restores the user's original clipboard.
    func acceptCurrentCorrection() {
        guard let result = currentResult, !isPanelLoading else { return }

        if result.correctedText == originalCapturedText {
            dismissPanel()
            return
        }

        let targetApp = sourceApplication
        let textToPaste = result.correctedText

        dismissPanel()

        Task { @MainActor in
            if let targetApp, !targetApp.isActive {
                targetApp.activate()
                try? await Task.sleep(for: .milliseconds(45))
            }

            let snapshot = clipboardManager.saveSnapshot()
            clipboardManager.writeString(textToPaste)
            KeyEventSimulator.simulatePaste()

            try? await Task.sleep(for: .milliseconds(150))
            clipboardManager.restore(snapshot)

            statusMessage = Self.readyStatusMessage
        }
    }

    /// Copies corrected_text to the clipboard and closes the floating panel without pasting.
    func copyCurrentCorrection() {
        guard let result = currentResult, !isPanelLoading else { return }
        clipboardManager.writeString(result.correctedText)
        dismissPanel()
        statusMessage = Self.readyStatusMessage
    }

    /// Cancels any in-flight request and dismisses the floating panel, leaving original text and clipboard intact.
    func dismissPanel() {
        activeRequestTask?.cancel()
        activeRequestTask = nil
        floatingPanelController.close()
        isPanelLoading = false
        isProcessing = false
        if statusMessage == "Processing..." {
            statusMessage = Self.readyStatusMessage
        }
    }

    private func captureAndShowDiffPanel() async {
        refreshAccessibilityStatus(prompt: true)
        guard isAccessibilityGranted else {
            statusMessage = "Accessibility permission required"
            startAccessibilityPolling()
            Self.logger.warning("Blocked grammar fix: Accessibility permission not granted.")
            return
        }

        guard let apiKey = keychain.readAPIKey(), !apiKey.isEmpty else {
            statusMessage = "Missing Gemini API key — open Settings"
            Self.logger.warning("Blocked grammar fix: Gemini API key is not configured.")
            SettingsWindowController.shared.show(appState: self)
            return
        }

        // If the panel was already open, dismiss it before capturing from the active app.
        if floatingPanelController.isVisible {
            dismissPanel()
            try? await Task.sleep(for: .milliseconds(30))
        }

        let frontmost = NSWorkspace.shared.frontmostApplication
        let capturedSourceApp = (frontmost?.bundleIdentifier == Bundle.main.bundleIdentifier) ? nil : frontmost
        let cursorLocation = NSEvent.mouseLocation

        // 1. Snapshot user's clipboard, clear, simulate Cmd+C, read selection, and immediately restore snapshot.
        let snapshot = clipboardManager.saveSnapshot()
        clipboardManager.clear()
        let changeCountAfterClear = clipboardManager.changeCount
        KeyEventSimulator.simulateCopy()

        try? await Task.sleep(for: .milliseconds(100))
        if clipboardManager.changeCount == changeCountAfterClear {
            try? await Task.sleep(for: .milliseconds(50))
        }

        let copiedText = clipboardManager.readString()
        clipboardManager.restore(snapshot)

        guard let selectedText = copiedText,
              !selectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            Self.logger.debug("No highlighted text copied; restored clipboard and aborted silently.")
            return
        }

        // 2. Initialize floating panel session state and show panel near mouse cursor.
        let initialPreset = presetStore.defaultPreset
        sourceApplication = capturedSourceApp
        originalCapturedText = selectedText
        selectedPresetID = initialPreset.id
        diffViewMode = .diff
        currentResult = nil
        diffSegments = []
        panelErrorMessage = nil
        isSummaryExpanded = true

        floatingPanelController.show(appState: self, near: cursorLocation)

        // 3. Query Gemini with Structured Outputs.
        runGeminiQuery(for: initialPreset)
    }

    private func runGeminiQuery(for preset: TonePreset) {
        activeRequestTask?.cancel()

        guard let apiKey = keychain.readAPIKey(), !apiKey.isEmpty else {
            panelErrorMessage = GeminiError.missingAPIKey.localizedDescription
            statusMessage = "Missing Gemini API key — open Settings"
            isPanelLoading = false
            isProcessing = false
            return
        }

        let originalText = originalCapturedText
        let model = selectedModel

        isPanelLoading = true
        isProcessing = true
        panelErrorMessage = nil
        statusMessage = "Processing..."

        activeRequestTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let result = try await self.geminiClient.rewrite(
                    text: originalText,
                    preset: preset,
                    model: model,
                    apiKey: apiKey
                )

                guard !Task.isCancelled else { return }

                self.currentResult = result
                self.diffSegments = DiffEngine.computeDiff(
                    original: originalText,
                    corrected: result.correctedText
                )
                self.isPanelLoading = false
                self.isProcessing = false
                self.statusMessage = Self.readyStatusMessage
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                let message = error.localizedDescription
                self.panelErrorMessage = message
                self.isPanelLoading = false
                self.isProcessing = false
                self.statusMessage = "Error: \(message)"
                Self.logger.error("Gemini request failed: \(message, privacy: .public)")
            }
        }
    }

    private func startAccessibilityPolling() {
        accessibilityPollTask?.cancel()
        accessibilityPollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self else { return }
                let trusted = AccessibilityManager.checkTrust(prompt: false)
                self.isAccessibilityGranted = trusted
                if trusted {
                    if self.statusMessage == "Accessibility permission required" {
                        self.statusMessage = Self.readyStatusMessage
                    }
                    self.accessibilityPollTask = nil
                    return
                }
            }
        }
    }
}
