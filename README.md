# MyGrammar

A native, zero-dependency macOS 14+ menu bar grammar & tone assistant powered by the Google Gemini REST API (`SwiftUI`, `AppKit`, `Carbon`, `ApplicationServices`, `Security`, `ServiceManagement`).

![MyGrammar Demo](docs/demo.gif)

*[Download silent HD demo video (MP4, no audio)](docs/demo.mp4)*

## Features
- **Menu-Bar-Only Agent (`LSUIElement = true`)**: Runs cleanly in the menu bar (`text.badge.checkmark` / `ellipsis.circle`) with no Dock icon.
- **Floating Diff Popover (`NSPanel`)**: Pressing **`⌘⇧G`** captures your highlighted text, restores your clipboard immediately, and opens a borderless floating panel near your mouse cursor without stealing focus from your active editor.
- **Word-Level Visual Diff & Summary**: Powered by Swift's `CollectionDifference` with red strikethrough deletions, green highlighted additions, a **Diff / Clean** toggle, a collapsible bullet summary from Gemini Structured Outputs, and a `"Looks good — no changes needed"` state.
- **Tone Presets (`⌘1`–`⌘4`)**: Switch between **Fix Grammar**, **Concise**, **Professional**, and **Friendly** (or your own custom presets) directly inside the panel — always re-running on the **original** captured text.
- **macOS Keychain & Expanded Settings**: Stores your Gemini API key securely in the macOS Keychain (with automatic migration from Phase 1 `UserDefaults`), plus a **Test Connection** check, **Gemini 3.5 Flash-Lite / Flash** model selector, **Launch at Login** (`SMAppService.mainApp`), and a **Tone Presets Editor**.

---

## Keyboard Shortcuts (Floating Panel)

| Shortcut | Action |
| --- | --- |
| **`⌘⇧G`** | Open floating diff popover for currently highlighted text |
| **`Return` / `Enter`** | Close panel, paste corrected text into the active app (`⌘V`), and restore your original clipboard |
| **`⌘C`** | Copy corrected text to the clipboard and close panel without pasting |
| **`⌘1` – `⌘4`** | Switch tone preset and re-run on the original captured text |
| **`Esc`** *(or click outside)* | Dismiss panel and leave original text & clipboard untouched |

---

## Build & Run

### 1. Build the `.app` Bundle
```bash
make app
```
*(Or run `./scripts/build_app.sh release` directly.)*

### 2. Launch
```bash
open build/MyGrammar.app
```
*(Or run `make run` to build and launch in one step.)*

### 3. Grant Accessibility Permissions
1. Accept the macOS Accessibility prompt on first launch, or click the MyGrammar menu bar icon → **Open Accessibility Settings...**.
2. In **System Settings → Privacy & Security → Accessibility**, enable **MyGrammar** (or click **`+`** and add `build/MyGrammar.app`).
3. If you rebuild `build/MyGrammar.app`, remove the old entry (`-`) and re-add the new bundle so macOS trusts the updated ad-hoc signature.

### 4. Configure API Key & Preferences
Open **Settings...** (`⌘,`) from the menu bar icon to:
- Paste your Gemini API key into Keychain and verify it with **Test Connection**.
- Switch between `gemini-3.5-flash-lite` (default) and `gemini-3.5-flash`.
- Enable **Launch MyGrammar at Login**.
- Customize or reset the tone preset prompts.

---

## Running Unit Tests

```bash
make test
```
*(Runs `swift test --enable-swift-testing --disable-xctest` covering `GeminiClient`, `DiffEngine`, `KeychainHelper`, and `TonePresetStore`.)*
