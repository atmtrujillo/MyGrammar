import AppKit
import SwiftUI

enum DiffViewMode: String, CaseIterable {
    case diff = "Diff"
    case clean = "Clean"
}

/// Borderless, non-activating floating NSPanel that can still become key to receive keyboard shortcuts
/// without stealing application activation from the previously active editor.
private final class FloatingDiffPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class FloatingPanelController {
    private static let defaultSize = NSSize(width: 480, height: 340)
    private static let screenPadding: CGFloat = 12
    private static let cursorOffset: CGFloat = 14

    private var panel: FloatingDiffPanel?
    private var localKeyMonitor: Any?
    private var globalMouseMonitor: Any?
    private var resignKeyObserver: NSObjectProtocol?

    private weak var appState: AppState?

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func show(appState: AppState, near anchorPoint: NSPoint) {
        self.appState = appState

        let panel = ensurePanel(for: appState)
        let targetOrigin = Self.clampedOrigin(
            near: anchorPoint,
            panelSize: panel.frame.size,
            screens: NSScreen.screens
        )
        panel.setFrameOrigin(targetOrigin)

        installMonitors(for: panel)
        // Make key & order front WITHOUT calling NSApp.activate so the active app retains focus.
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        removeMonitors()
        panel?.orderOut(nil)
    }

    /// Computes a bottom-left origin near `anchorPoint` clamped strictly inside the active screen's `visibleFrame`.
    static func clampedOrigin(
        near anchorPoint: NSPoint,
        panelSize: NSSize,
        screens: [NSScreen]
    ) -> NSPoint {
        let activeScreen = screens.first { NSMouseInRect(anchorPoint, $0.frame, false) }
            ?? NSScreen.main
            ?? screens.first

        guard let visibleFrame = activeScreen?.visibleFrame else {
            return NSPoint(x: anchorPoint.x, y: anchorPoint.y - panelSize.height)
        }

        let insetFrame = visibleFrame.insetBy(dx: screenPadding, dy: screenPadding)

        // Prefer placing below and slightly right of the cursor; flip above cursor if near bottom edge.
        let desiredX = anchorPoint.x + cursorOffset
        let belowY = anchorPoint.y - panelSize.height - cursorOffset
        let aboveY = anchorPoint.y + cursorOffset
        let desiredY = belowY >= insetFrame.minY ? belowY : aboveY

        let maxX = max(insetFrame.minX, insetFrame.maxX - panelSize.width)
        let maxY = max(insetFrame.minY, insetFrame.maxY - panelSize.height)

        let clampedX = min(max(desiredX, insetFrame.minX), maxX)
        let clampedY = min(max(desiredY, insetFrame.minY), maxY)
        return NSPoint(x: clampedX, y: clampedY)
    }

    private func ensurePanel(for appState: AppState) -> FloatingDiffPanel {
        if let existing = panel {
            return existing
        }

        let newPanel = FloatingDiffPanel(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        newPanel.level = .floating
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.hidesOnDeactivate = false
        newPanel.isMovableByWindowBackground = true

        let hostingView = NSHostingView(rootView: FloatingDiffView(appState: appState))
        hostingView.frame = NSRect(origin: .zero, size: Self.defaultSize)
        newPanel.contentView = hostingView

        self.panel = newPanel
        return newPanel
    }

    private func installMonitors(for panel: FloatingDiffPanel) {
        removeMonitors()

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible else { return event }
            return self.handleKeyEvent(event) ? nil : event
        }

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let panel = self.panel, panel.isVisible else { return }
                let clickLocation = NSEvent.mouseLocation
                if !panel.frame.contains(clickLocation) {
                    self.appState?.dismissPanel()
                }
            }
        }

        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isVisible else { return }
                self.appState?.dismissPanel()
            }
        }
    }

    private func removeMonitors() {
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
            self.resignKeyObserver = nil
        }
    }

    /// Returns `true` if the keyboard event was handled and consumed by the floating panel.
    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        guard let appState else { return false }

        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Esc -> Cancel & dismiss
        if event.keyCode == 53 {
            appState.dismissPanel()
            return true
        }

        // Return (36) or Keypad Enter (76) -> Accept & paste
        if (event.keyCode == 36 || event.keyCode == 76) && modifiers.isEmpty {
            appState.acceptCurrentCorrection()
            return true
        }

        // Cmd+C -> Copy corrected text and close without pasting
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "c" {
            appState.copyCurrentCorrection()
            return true
        }

        // Cmd+1..Cmd+4 -> Switch tone presets and re-run on original captured text
        if modifiers == .command,
           let chars = event.charactersIgnoringModifiers,
           let number = Int(chars),
           (1...4).contains(number)
        {
            appState.selectPreset(at: number - 1)
            return true
        }

        return false
    }
}

// MARK: - SwiftUI Floating Popover View

private struct FloatingDiffView: View {
    let appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerBar
            Divider().opacity(0.4)
            contentBody
            if let summary = appState.currentResult?.changesSummary, !summary.isEmpty {
                summarySection(summary)
            }
            Divider().opacity(0.4)
            footerBar
        }
        .padding(14)
        .frame(width: 480)
        .frame(minHeight: 210, maxHeight: 420)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
        )
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(appState.presetStore.presets.enumerated()), id: \.element.id) { index, preset in
                        let isSelected = appState.selectedPresetID == preset.id
                        Button {
                            appState.selectPreset(preset)
                        } label: {
                            HStack(spacing: 4) {
                                if index < 4 {
                                    Text("⌘\(index + 1)")
                                        .font(.system(size: 10, weight: .medium, design: .rounded))
                                        .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
                                }
                                Text(preset.name)
                                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.08))
                            )
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if appState.isPanelLoading {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.8)
            }

            diffCleanToggle
        }
    }

    private var diffCleanToggle: some View {
        HStack(spacing: 2) {
            ForEach(DiffViewMode.allCases, id: \.self) { mode in
                let isSelected = appState.diffViewMode == mode
                Button {
                    appState.diffViewMode = mode
                } label: {
                    Text(mode.rawValue)
                        .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isSelected ? Color.primary.opacity(0.14) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
    }

    @ViewBuilder
    private var contentBody: some View {
        if let errorMessage = appState.panelErrorMessage {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(errorMessage)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("Retry") {
                    appState.retryCurrentPreset()
                }
                .controlSize(.small)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else if let result = appState.currentResult {
            if appState.isCurrentResultUnchanged {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text("Looks good — no changes needed")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    ScrollView {
                        Text(result.correctedText)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(maxHeight: 150)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .opacity(appState.isPanelLoading ? 0.6 : 1.0)
            } else {
                ScrollView {
                    Group {
                        if appState.diffViewMode == .diff {
                            Text(DiffEngine.makeAttributedDiff(segments: appState.diffSegments))
                        } else {
                            Text(result.correctedText)
                                .textSelection(.enabled)
                        }
                    }
                    .font(.system(size: 13.5))
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                }
                .frame(minHeight: 72, maxHeight: 190)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .opacity(appState.isPanelLoading ? 0.6 : 1.0)
            }
        } else {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text("Checking with \(appState.selectedModel.shortName)...")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .center)
        }
    }

    private func summarySection(_ bullets: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                appState.isSummaryExpanded.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: appState.isSummaryExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                    Text("Changes (\(bullets.count))")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)

            if appState.isSummaryExpanded {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(bullets.enumerated()), id: \.offset) { _, bullet in
                        HStack(alignment: .top, spacing: 6) {
                            Text("•")
                                .foregroundStyle(.secondary)
                            Text(bullet)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                }
                .padding(.leading, 4)
            }
        }
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            Button {
                appState.acceptCurrentCorrection()
            } label: {
                HStack(spacing: 4) {
                    Text("↩")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                    Text("Replace")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(appState.currentResult == nil || appState.isPanelLoading)

            Button {
                appState.copyCurrentCorrection()
            } label: {
                HStack(spacing: 4) {
                    Text("⌘C")
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                    Text("Copy")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(appState.currentResult == nil || appState.isPanelLoading)

            Spacer()

            Text("⌘1–4 Tone")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)

            Button {
                appState.dismissPanel()
            } label: {
                Text("esc Cancel")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
    }
}
