# Changelog

All notable changes to Pluck are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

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
