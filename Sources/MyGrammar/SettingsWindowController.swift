import AppKit
import Observation
import ServiceManagement
import SwiftUI

/// Manages the expanded Settings window (Keychain API key + Test Connection, Model selector,
/// Launch at Login via SMAppService, and Tone Presets editor).
@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()

    private var window: NSWindow?
    private var viewModel: SettingsViewModel?

    private init() {}

    func show(appState: AppState = .shared) {
        if let window, let viewModel {
            viewModel.reloadFromSystem()
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }

        let model = SettingsViewModel(appState: appState)
        self.viewModel = model

        let hostingController = NSHostingController(rootView: SettingsView(viewModel: model) { [weak self] in
            self?.window?.close()
        })

        let window = NSWindow(contentViewController: hostingController)
        window.title = "MyGrammar Settings"
        window.styleMask = [.titled, .closable, .resizable]
        window.minSize = NSSize(width: 540, height: 500)
        window.setContentSize(NSSize(width: 560, height: 560))
        window.isReleasedWhenClosed = false
        window.center()

        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Installs a minimal Edit menu so Cmd+X/C/V/A work natively inside text fields for LSUIElement apps.
    static func installStandardEditMenuIfNeeded() {
        let mainMenu = NSApp.mainMenu ?? NSMenu()
        let hasEditMenu = mainMenu.items.contains { $0.title == "Edit" }
        guard !hasEditMenu else { return }

        let editMenuItem = NSMenuItem()
        editMenuItem.title = "Edit"

        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)
        NSApp.mainMenu = mainMenu
    }
}

@MainActor
@Observable
private final class SettingsViewModel {
    let appState: AppState
    private let keychain: KeychainHelper
    private let geminiClient = GeminiClient()

    // API Key state
    var apiKeyInput: String = ""
    var isKeyVisible: Bool = false
    var keySaveStatus: String?
    var keySaveIsError: Bool = false

    // Test Connection state
    var isTestingConnection: Bool = false
    var testConnectionMessage: String?
    var testConnectionSucceeded: Bool = false

    // Launch at Login state
    var launchAtLoginEnabled: Bool = false
    var launchAtLoginNeedsApproval: Bool = false
    var launchAtLoginMessage: String?

    // Presets editor state
    var selectedPresetID: UUID?

    init(appState: AppState, keychain: KeychainHelper = .shared) {
        self.appState = appState
        self.keychain = keychain
        self.selectedPresetID = appState.presetStore.presets.first?.id
        reloadFromSystem()
    }

    var hasSavedKey: Bool {
        !apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var selectedPreset: TonePreset? {
        guard let selectedPresetID else { return appState.presetStore.presets.first }
        return appState.presetStore.presets.first { $0.id == selectedPresetID }
            ?? appState.presetStore.presets.first
    }

    func reloadFromSystem() {
        apiKeyInput = keychain.readAPIKey() ?? ""
        refreshLaunchAtLoginStatus()
        if selectedPresetID == nil || !appState.presetStore.presets.contains(where: { $0.id == selectedPresetID }) {
            selectedPresetID = appState.presetStore.presets.first?.id
        }
    }

    func saveAPIKey() {
        do {
            try keychain.saveAPIKey(apiKeyInput)
            apiKeyInput = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
            keySaveIsError = false
            keySaveStatus = apiKeyInput.isEmpty ? "API key removed from Keychain." : "Saved securely in macOS Keychain."
        } catch {
            keySaveIsError = true
            keySaveStatus = error.localizedDescription
        }
    }

    func clearAPIKey() {
        apiKeyInput = ""
        saveAPIKey()
        testConnectionMessage = nil
    }

    func pasteAPIKey() {
        if let pasted = NSPasteboard.general.string(forType: .string) {
            apiKeyInput = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
            saveAPIKey()
        }
    }

    func testConnection() {
        let key = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            testConnectionSucceeded = false
            testConnectionMessage = "Enter an API key first."
            return
        }

        // Persist the key before testing so the user doesn't lose a working key.
        saveAPIKey()

        isTestingConnection = true
        testConnectionMessage = nil
        let model = appState.selectedModel

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let elapsed = try await self.geminiClient.testConnection(apiKey: key, model: model)
                let ms = Int((elapsed * 1000).rounded())
                self.testConnectionSucceeded = true
                self.testConnectionMessage = "Connected to \(model.rawValue) (\(ms)ms)"
            } catch {
                self.testConnectionSucceeded = false
                self.testConnectionMessage = error.localizedDescription
            }
            self.isTestingConnection = false
        }
    }

    func refreshLaunchAtLoginStatus() {
        let status = SMAppService.mainApp.status
        launchAtLoginEnabled = (status == .enabled)
        launchAtLoginNeedsApproval = (status == .requiresApproval)
        if status == .requiresApproval {
            launchAtLoginMessage = "Approval required in System Settings → General → Login Items."
        } else {
            launchAtLoginMessage = nil
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refreshLaunchAtLoginStatus()
        } catch {
            launchAtLoginMessage = "Unable to update Login Item: \(error.localizedDescription)"
            refreshLaunchAtLoginStatus()
        }
    }

    func updateSelectedPresetName(_ newName: String) {
        guard var preset = selectedPreset else { return }
        preset.name = newName
        appState.presetStore.updatePreset(preset)
    }

    func updateSelectedPresetPrompt(_ newPrompt: String) {
        guard var preset = selectedPreset else { return }
        preset.systemPrompt = newPrompt
        appState.presetStore.updatePreset(preset)
    }

    func addNewPreset() {
        let created = appState.presetStore.addPreset(
            name: "Custom Tone",
            systemPrompt: "Rewrite the text to be clearer while preserving the original meaning and formatting."
        )
        selectedPresetID = created.id
    }

    func deleteSelectedPreset() {
        guard let id = selectedPreset?.id, appState.presetStore.presets.count > 1 else { return }
        appState.presetStore.deletePreset(id: id)
        selectedPresetID = appState.presetStore.presets.first?.id
    }

    func resetPresetsToDefaults() {
        appState.presetStore.resetToDefaults()
        selectedPresetID = appState.presetStore.presets.first?.id
    }
}

private struct SettingsView: View {
    let viewModel: SettingsViewModel
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    apiKeySection
                    Divider()
                    modelAndLoginSection
                    Divider()
                    presetsEditorSection
                }
                .padding(20)
            }

            Divider()

            HStack {
                Text("Shortcut: ⌘⇧G to open floating diff popover")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") {
                    viewModel.saveAPIKey()
                    onClose()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(minWidth: 540, minHeight: 500)
    }

    private var apiKeySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Google Gemini API Key")
                .font(.headline)

            Text("Stored securely in your macOS Keychain.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                let keyBinding = Binding(
                    get: { viewModel.apiKeyInput },
                    set: { viewModel.apiKeyInput = $0 }
                )

                Group {
                    if viewModel.isKeyVisible {
                        TextField("AIza...", text: keyBinding)
                    } else {
                        SecureField("AIza...", text: keyBinding)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    viewModel.saveAPIKey()
                }

                Button(viewModel.isKeyVisible ? "Hide" : "Show") {
                    viewModel.isKeyVisible.toggle()
                }

                Button("Paste") {
                    viewModel.pasteAPIKey()
                }
            }

            HStack(spacing: 10) {
                Button("Save Key") {
                    viewModel.saveAPIKey()
                }

                Button {
                    viewModel.testConnection()
                } label: {
                    HStack(spacing: 6) {
                        if viewModel.isTestingConnection {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.75)
                        }
                        Text("Test Connection")
                    }
                }
                .disabled(viewModel.isTestingConnection || !viewModel.hasSavedKey)

                if viewModel.hasSavedKey {
                    Button("Clear", role: .destructive) {
                        viewModel.clearAPIKey()
                    }
                }
            }

            if let testMessage = viewModel.testConnectionMessage {
                HStack(spacing: 6) {
                    Image(systemName: viewModel.testConnectionSucceeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(viewModel.testConnectionSucceeded ? .green : .red)
                    Text(testMessage)
                        .font(.caption)
                        .foregroundStyle(viewModel.testConnectionSucceeded ? Color.primary : Color.red)
                }
            } else if let saveStatus = viewModel.keySaveStatus {
                HStack(spacing: 6) {
                    Image(systemName: viewModel.keySaveIsError ? "exclamationmark.triangle.fill" : "lock.fill")
                        .foregroundStyle(viewModel.keySaveIsError ? .orange : .green)
                    Text(saveStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var modelAndLoginSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Model & Startup")
                .font(.headline)

            HStack {
                Text("Gemini Model")
                    .frame(width: 110, alignment: .leading)
                Picker(
                    "Gemini Model",
                    selection: Binding(
                        get: { viewModel.appState.selectedModel },
                        set: { viewModel.appState.selectedModel = $0 }
                    )
                ) {
                    ForEach(GeminiModel.allCases) { model in
                        Text(model.displayName).tag(model)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 260)
            }

            HStack(spacing: 12) {
                Toggle(
                    "Launch MyGrammar at Login",
                    isOn: Binding(
                        get: { viewModel.launchAtLoginEnabled },
                        set: { viewModel.setLaunchAtLogin($0) }
                    )
                )

                if viewModel.launchAtLoginNeedsApproval {
                    Button("Open Login Items...") {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                    .controlSize(.small)
                }
            }

            if let loginMessage = viewModel.launchAtLoginMessage {
                Text(loginMessage)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var presetsEditorSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Tone Presets")
                    .font(.headline)
                Spacer()
                Button("Add Preset") {
                    viewModel.addNewPreset()
                }
                .controlSize(.small)

                Button("Reset to Defaults") {
                    viewModel.resetPresetsToDefaults()
                }
                .controlSize(.small)
            }

            Text("First 4 presets map to ⌘1–⌘4 in the floating diff popover.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(alignment: .top, spacing: 12) {
                // Preset list
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(viewModel.appState.presetStore.presets.enumerated()), id: \.element.id) { index, preset in
                        let isSelected = viewModel.selectedPreset?.id == preset.id
                        Button {
                            viewModel.selectedPresetID = preset.id
                        } label: {
                            HStack(spacing: 6) {
                                if index < 4 {
                                    Text("⌘\(index + 1)")
                                        .font(.system(size: 10, weight: .medium, design: .rounded))
                                        .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
                                }
                                Text(preset.name)
                                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isSelected ? Color.accentColor : Color.clear)
                            )
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                .frame(width: 155)
                .padding(6)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                // Selected preset detail editor
                if let preset = viewModel.selectedPreset {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            TextField(
                                "Preset Name",
                                text: Binding(
                                    get: { preset.name },
                                    set: { viewModel.updateSelectedPresetName($0) }
                                )
                            )
                            .textFieldStyle(.roundedBorder)

                            if viewModel.appState.presetStore.presets.count > 1 {
                                Button("Delete", role: .destructive) {
                                    viewModel.deleteSelectedPreset()
                                }
                                .controlSize(.small)
                            }
                        }

                        Text("System Prompt")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        TextEditor(
                            text: Binding(
                                get: { preset.systemPrompt },
                                set: { viewModel.updateSelectedPresetPrompt($0) }
                            )
                        )
                        .font(.system(size: 12))
                        .frame(minHeight: 110, maxHeight: 140)
                        .padding(4)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1)
                        )
                    }
                }
            }
        }
    }
}
