# Changelog

All notable changes to Pluck are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.3] - 2026-12-28

### Added
- **Pre-Helix Input Gain (`-24` to `+24 dB`), independent Input Mute, Auto-Calibrate & Guitar Slots**: zero-latency `InputGainAudioUnit` (5 ms per-sample exponential smoothing) before Helix in both Direct and Buffered modes, with a dedicated title-bar mic button and popover, `Engine` menu items (`⇧⌥⌘↑` / `⇧⌥⌘↓` / `⇧⌥⌘0`, plus **Mute Input**), and MIDI Learn **Input Mute** (`Ch 1 · CC 106`; existing **Mute** renamed to **Output Mute** while keeping saved bindings). Includes independent click-free **Input Mute** (never persisted, lets Helix tails ring out and allows dialing gain while muted), post-gain **IN** metering with decaying peak-hold marker + numeric readout and Helix sweet-spot zone (`-18` to `-12 dBFS`), pre-gain hardware ADC clipping warning, 1-click **Auto** strum calibration (works while muted, targets `-12 dBFS` peak, aborts on silence or hardware clip), 3 persisted quick-recall **Guitar Slots** (click to recall/save, right-click to overwrite/rename/clear), built-in mic feedback boost warning, right-click quick menus on both gain buttons, `⌥`-click / double-click slider reset to `0 dB` (both Input and Output), sidebar clickable `MUTE` pills and non-zero trim tags, and Input Gain reporting in **Help → Copy Audio Diagnostics**.
- **Title-bar Audio DSP load ("CPU") meter**: lock-free real-time render-budget meter in the trailing right of the title bar (always visible with sidebar collapsed), showing a `CPU` label, mini horizontal bar (`green` `<70%`, `orange` `70–89%`, `red` `≥90%` or latched overload), and ~4 Hz monospace `%` (dimmed `—` when stopped so layout never shifts). Includes a fast hover tooltip (avg %, peak %, buffer budget ms, and overload count), click-to-reset peak/overloads, and Audio DSP load reporting in **Help → Copy Audio Diagnostics**.
- **Redesigned floating MIDI panel (`⇧⌘M` / `Engine → MIDI…`)**: replaced the cramped sidebar MIDI row and auto-closing popover with a calm right-side title-bar MIDI status pill (color-coded LED blinks: green = Helix, blue = Pluck action, amber = stopped; persistent text only for `Off`, `Disconnected`, or `Learning…`) and a non-blocking, 560 pt floating utility panel that works over native macOS Full Screen without jumping Spaces. Includes a single-row Inputs bar, a Bluetooth-blue icon-only **Bluetooth MIDI…** button, a `⋯` menu (`Connected` status, **Audio MIDI Setup…**, **Clear All Mappings**), and two tabs: **Pluck Control** and **Monitor**.
- **Pluck MIDI Control with Learn**: map any MIDI CC, Note, or Program Change (channel + message number, `Esc` cancels Learn, duplicate reassignment notice, persisted in `UserDefaults`) to control **Output Mute**, **Input Mute**, **Full-Screen Helix** (native macOS Full Screen + auto-hidden sidebar, restoring sidebar state on exit), **Start / Stop Engine** (works even while stopped), and **Bypass Plugin**. Ships with non-conflicting out-of-the-box defaults on **Ch 1** (**Output Mute** = `CC 102`, **Input Mute** = `CC 106`, **Full-Screen Helix** = `CC 103`, **Start / Stop Engine** = `CC 104`, **Bypass Plugin** = `CC 105`), plus **Reset to Defaults** and persistent **Clear All Mappings** in the `⋯` menu. Defaults to **Toggle** (triggers on any CC value `0–127`, including single-shot `CC = 0` Bluetooth controllers like `FootCtrlPlus` / M-VAVE Chocolate), with per-mapping **Press ≥ 64** (ignores momentary `0` releases), **Follow**/**Hold** mode, and optional **Also → Helix** pass-through (consumed by default). Ignored releases remain visible in the **Monitor** Live Log (`Ignored: <Action> (val < 64)`), and Monitor's **Test MIDI** `Send` button also triggers mapped Pluck Control actions (including while the engine is stopped).
- **Click-free Output Mute toggle**: added a **Mute** / **Unmute** toggle in the Output Gain popover and **Engine** menu (synced with MIDI Mute) using `RampedGainAudioUnit`'s 5 ms ramp so the engine and Helix MIDI stay active; restores the previous gain level on unmute and never persists mute across relaunches.
- **MIDI log `.txt` export**: added **Export .txt…** in the Monitor tab to save the rolling MIDI log (with export metadata header, timestamps, source names, Helix hints, and delivery badges) as a plain-text file.
- **Donation menu item & one-time prompt**: added **Pluck → Donate…** directly below **Check for Updates…** (opens Ko-fi), and a one-time alert sheet on the 5th user launch (excluding internal plugin-switch and update relaunches; clicking **Donate…** in the menu does not suppress it).
- **Auto-reconnect audio (`Pluck → Settings…`, `⌘,`)**: enabled by default; when an active input or output device disconnects while Pluck is open, audio stops safely, the picker keeps `<Name> (Disconnected)` without switching to fallback devices, and the device is re-selected automatically when it returns (matching CoreAudio UID first, then exact device name across USB ports, restoring input channel). Resumes audio only if the engine was running when it dropped (with one retry on transient wake-up errors and feedback-risk skipping), cancels on manual stop/device pick/plugin switch, and reports the setting in Audio Diagnostics.
- **Startup settings (`Pluck → Settings…`, `⌘,`)**: independent **Open in Full Screen** (enters native macOS full screen on launch while preserving sidebar state and avoiding AU editor window-resize conflicts) and **Auto-Start Engine** (starts once the plugin finishes loading, waits and restores saved input channel if a saved audio device isn't connected yet, cancels on manual intervention, skips on built-in microphone + speaker acoustic feedback risk, stays stopped after plugin-switch relaunches, and remains launch-only on mid-session disconnects), plus startup flag reporting in Audio Diagnostics.
- **Direct single-device duplex mode**: automatically bypasses `AudioInputCapturer` and the 512-frame `AudioRingBuffer` (~10.7 ms at 48 kHz) whenever input and output share the same non-multi-output device and sample rate, using a zero-latency in-process `InputChannelSelectAudioUnit` (supporting 1–N discrete channels with inline RMS/peak input metering) and automatic fallback to the ring buffer if duplex setup fails.
- **`Direct` / `Buffered` audio-path badge** next to `BUFFER` with hover tooltips, accurate fractional sample-rate formatting (e.g. `44.1 kHz`), and active path reporting in Audio Diagnostics.

### Changed
- Renamed the red sidebar **Mute** button (`⌘.`) to **Panic** (stops the engine and mutes all audio) to distinguish it clearly from the new click-free **Input Mute** and **Output Mute** toggles.
- Updated `Help → Copy Audio Diagnostics` to include mapped **MIDI Pluck Control** bindings and `pluckActions` count.

### Fixed
- Guarded Sparkle `appcast.xml` publishing in `.github/workflows/release.yml` so ad-hoc/unsigned `workflow_dispatch` builds can never be pushed as production updates.
- Fixed MIDI Learn race conditions with `cancelLearn()` / re-arming and ring-buffer overflow wedges via a dedicated generation-tagged capture slot on `MIDISink`.
- Replaced `AVAudioConverter` closure bridging in `AudioInputCapturer` with a zero-allocation, ARC-free C `AudioConverterFillComplexBuffer` resampler.
- Replaced blocking `Thread.sleep` sample-rate polling on `audioQueue` with non-blocking `asyncAfter` retries, added `LiveAudioBackend.deinit` and RAII `ProcessInfo` activity assertions, clamped corrupt `pluck.selectedBufferSize` defaults safely, and switched peak-hold updates in `AudioRingBuffer` and `DSPLoadMetrics` to a lock-free C11 CAS float-max helper.
- Fixed `LaunchFullScreenController` mid-transition toggle handling and pre-existing full-screen preservation, `AUViewRepresentable` dynamic sizing and deferred window auto-fit, `ResettableGainSlider` keyboard/VoiceOver persistence, `MIDIPanelController` macOS 12/13+ top-edge resizing, `MIDIControlBinding` `Codable` clamping/deduplication, failed plugin-switch relaunch rollback, and `TooltipPresenter` panel cleanup.
- Clarified Panic menu/tooltip wording (`Stop Engine` / `Silence Audio`), stopped-switch resume messaging, `MIDIMonitorEntry` ignored-event badge reasons, `Test MIDI` tooltip mode label, and made the Output clipping banner click-to-dismiss.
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
