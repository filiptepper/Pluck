# Changelog

All notable changes to Pluck are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- **Title-bar Audio DSP load ("CPU") meter**: lock-free real-time render-budget meter in the trailing right of the title bar (always visible with sidebar collapsed), showing a `CPU` label, mini horizontal bar (`green` `<70%`, `orange` `70–89%`, `red` `≥90%` or latched overload), and ~4 Hz monospace `%` (dimmed `—` when stopped so layout never shifts). Includes a fast hover tooltip (avg %, peak %, buffer budget ms, and overload count), click-to-reset peak/overloads, and Audio DSP load reporting in **Help → Copy Audio Diagnostics**.
- **Donation menu item & one-time prompt**: added **Pluck → Donate…** directly below **Check for Updates…** (opens Ko-fi), and a one-time alert sheet on the 5th user launch (excluding internal plugin-switch and update relaunches; clicking **Donate…** in the menu does not suppress it).
- **Auto-reconnect audio (`Pluck → Settings…`, `⌘,`)**: enabled by default; when an active input or output device disconnects while Pluck is open, audio stops safely, the picker keeps `<Name> (Disconnected)` without switching to fallback devices, and the device is re-selected automatically when it returns (matching CoreAudio UID first, then exact device name across USB ports, restoring input channel). Resumes audio only if the engine was running when it dropped (with one retry on transient wake-up errors and feedback-risk skipping), cancels on manual stop/device pick/plugin switch, and reports the setting in Audio Diagnostics.
- **Startup settings (`Pluck → Settings…`, `⌘,`)**: independent **Open in Full Screen** (enters native macOS full screen on launch while preserving sidebar state and avoiding AU editor window-resize conflicts) and **Auto-Start Engine** (starts once the plugin finishes loading, waits and restores saved input channel if a saved audio device isn't connected yet, cancels on manual intervention, skips on built-in microphone + speaker acoustic feedback risk, stays stopped after plugin-switch relaunches, and remains launch-only on mid-session disconnects), plus startup flag reporting in Audio Diagnostics.
- **Direct single-device duplex mode**: automatically bypasses `AudioInputCapturer` and the 512-frame `AudioRingBuffer` (~10.7 ms at 48 kHz) whenever input and output share the same non-multi-output device and sample rate, using a zero-latency in-process `InputChannelSelectAudioUnit` (supporting 1–N discrete channels with inline RMS/peak input metering) and automatic fallback to the ring buffer if duplex setup fails.
- **`Direct` / `Buffered` audio-path badge** next to `BUFFER` with hover tooltips, accurate fractional sample-rate formatting (e.g. `44.1 kHz`), and active path reporting in Audio Diagnostics.

### Fixed
- Changing buffer size while running now reconfigures cleanly and updates the estimated round-trip latency readout.
- Recovers automatically when `AVAudioEngineConfigurationChange` stops the audio engine while selected devices remain connected, while preserving disconnect safety stops.

## [1.2] - 2026-12-23

### Added
- **Post-Helix output gain control** (`-∞` to `+12 dB`): zero-latency `RampedGainAudioUnit` with 5 ms per-sample exponential smoothing, title-bar popover with live post-gain output VU meter and clipping warning, `0.0 dB` reset, and persistence of the last non-muted level. Shortcuts: `Opt+Cmd+Up/Down` (1 dB steps) and `Opt+Cmd+0` (reset).
- **MIDI & Bluetooth MIDI support**: plug-and-play CoreMIDI 1.0 UMP forwarding to Helix Native and Helix Stadium Native (`All Devices` default, `Pluck` virtual MIDI port, per-device persistence with reconnect, and `Off`), built-in **Bluetooth MIDI…** pairing window, compact sidebar MIDI section with state-aware activity LED, and a **MIDI Monitor** popover with a 50-event log, Helix CC hints, and **Test MIDI** sender.
- **Automated updates via Sparkle 2**: EdDSA-signed appcast updates with automatic daily checks and **Check for Updates…** in the menu bar; saves plugin state and stops the audio engine cleanly before relaunching.
- **Collapsible sidebar** with a title-bar toggle and **View → Hide/Show Sidebar** (`Cmd+B`), remembered across launches.
- **Title-bar engine button** and an **Engine** menu, so `Ctrl+Space` and `Cmd+.` work while the sidebar is hidden.
- **Per-plugin minimum editor sizes** (Helix Native 954×425, Helix Stadium Native 853×600); the window's minimum adds the sidebar's width while it is shown. See `docs/plugin-editor-sizing.md`.

### Changed
- **Plugin switcher** buttons use the same flat style as the title-bar sidebar and engine buttons, with quick tooltips showing `Cmd+1` and `Cmd+2`.
- **In-process AU hosting, one plugin per launch:** the editor now resizes in step with the sidebar slide. Switching to the other plugin restarts Pluck (about 2 s) so the two plugins never share a process. See `docs/plugin-loading.md`.
- **Editor sizing:** the editor fills the window down to the plugin's minimum, instead of keeping its default size and being clipped in smaller windows.
- **Strict concurrency & tests:** enforced `-strict-concurrency=complete -warnings-as-errors` in CI, resolved lifecycle warnings, and made engine tests hermetic with start-path coverage.

### Fixed
- **Deleted plugin fallback (#8):** verifies AUv2 `.component` bundles and executables exist on disk, automatically falls back to the remaining installed Line 6 plugin when a cached registration is stale or fails to load, fixes `rescanPlugins()`/`retryLoadingPlugin()` edge cases, and adds an **Open \<Other Plugin\>** recovery button on the error screen.
- The title-bar part of the sidebar and divider no longer freezes during the sidebar slide.
- Corrected Xcode requirement (Xcode 14+) and ring buffer atomics description in documentation.

## [1.1] - 2026-12-21

### Added
- **Line 6 Helix Stadium Native support** (`aumf/6C63/LSIX`) alongside **Line 6 Helix Native** (`aumf/6HPA/LSIX`).
- **Unified toolbar plugin switcher** (`Helix Native` | `Helix Stadium`) shown automatically when both plugins are installed, hidden when only one is present (with the active plugin shown in the window title).
- **Plugin menu & shortcuts**: `Cmd+1` (Helix Native), `Cmd+2` (Helix Stadium Native), and `Rescan Plugins` in the macOS menu bar.
- **Per-plugin tone persistence**: Independent state files (`preset-helix-native.plist` and `preset-helix-stadium.plist`) with automatic migration of legacy `preset.plist` for Helix Native.
- **AU plugin latency reporting**: Includes reported Audio Unit DSP latency in the estimated round-trip latency readout and Audio Diagnostics report.
- **Recovery controls**: Added `Rescan Plugins` on the missing-plugin screen and `Retry` on plugin load errors.

### Changed
- **Out-of-process AU hosting** (`.loadOutOfProcess`): Isolates Line 6 Audio Units in Apple's `AUHostingService` to prevent Objective-C class collisions between Helix Native and Helix Stadium Native and keep Pluck resilient to plugin crashes.
- **Window & editor layout**: Auto-fits window dimensions to the active plugin's native editor size (`1034×656` for Helix Native, `1280×720` for Helix Stadium Native) clamped to the screen's visible frame, with an auto-hiding scroll container so the left sidebar is never clipped.
- **Safe live plugin switching**: Switching plugins stops an active audio engine first and prompts `Ctrl+Space` to resume, avoiding sudden volume jumps between presets.
- **Explicit Bus 0 routing**: Connects mono input to Bus 0 explicitly to support Helix Stadium Native's additional SideChain input bus.

## [1.0] - 2026-12-19

### Added
- Initial open-source release of Pluck for macOS 12.0+ (Apple Silicon & Intel Universal binary, Developer ID signed & notarized).
- Dedicated CoreAudio AUHAL input capture with lock-free atomic SPSC ring buffer and adaptive clock drift protection.
- Independent input/output device and channel routing, Multi-Output aggregate support, hardware-clamped buffer sizes, 30 Hz VU meters, and instant Panic Mute (`Cmd+.`).
- Line 6 Helix Native (`aumf/6HPA/LSIX`) Audio Unit hosting and automatic preset persistence.
