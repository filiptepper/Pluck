# Pluck

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)

Pluck is a lightweight, dedicated macOS host application built for running **Line 6 Helix Native** and **Helix Stadium Native** Audio Unit (AU) plugins for ultra-low-latency live guitar playing.

It decouples input and output routing, letting you plug your guitar into any physical audio interface (e.g. Focusrite Scarlett, iRig, MOTU) and route processed output directly to any output device (headphones, studio monitors, or Multi-Output configurations) without requiring manual aggregate device setup in Audio MIDI Setup.

---

## Key Features

- **Automatic Single-Device Direct Mode**: When input and output use the same non-multi-output audio interface at a matching sample rate, Pluck bypasses the ring buffer via a zero-latency in-process `InputChannelSelectAudioUnit` (~10.7 ms lower latency at 48 kHz), with automatic fallback to buffered mode and a `Direct` / `Buffered` sidebar indicator.
- **Dedicated CoreAudio HAL Input Capturer**: Direct, low-overhead hardware capture via AUHAL with exact channel mapping when input and output use separate devices.
- **Lock-Free Atomic SPSC Ring Buffer**: Power-of-two, memory-barrier synchronized lock-free ring buffer bridging the real-time IO render thread to `AVAudioSourceNode` without lock contention or memory allocation.
- **Adaptive Clock Drift Protection**: Monitors fill levels between independent input and output hardware clocks, preventing buffer underruns while maintaining minimal latency.
- **Flexible Channel Routing**: Select any physical input channel (e.g. Input 1 or Input 2) and route to stereo or multi-channel outputs with automatic channel mirroring.
- **Hardware-Clamped Buffer Sizes**: Select buffer frame sizes (32, 64, 128, 256, 512 samples) automatically validated and clamped to your output device's supported hardware range, with live round-trip latency display.
- **State & Tone Persistence**: Automatically saves and restores your selected input/output devices, input channel, buffer size, active plugin, and independent tone presets for Helix Native and Helix Stadium Native.
- **Real-Time VU Meters**: Thread-safe atomic level meters with dBFS readout and peak monitoring.
- **Native Plugin GUI & Toolbar Switcher**: Dynamically locates and embeds **Line 6 Helix Native** (`aumf/6HPA/LSIX`) and **Line 6 Helix Stadium Native** (`aumf/6C63/LSIX`) with auto-fit window sizing and a unified toolbar switcher when both are installed. The two plugins share Objective-C class names, so Pluck loads only one per launch: switching plugins quickly restarts Pluck with the other one.
- **Instant Panic & Click-Free Input/Output Mute**: Hit **Panic** (`Cmd+.`) to stop the engine and silence all audio immediately, or toggle click-free pre-Helix **Input Mute** (lets Helix reverb/delay tails ring out) and post-Helix **Output Mute** from the title-bar popovers, **Engine** menu, or MIDI (keeps the engine and Helix MIDI running).
- **Collapsible Sidebar**: Hide the controls sidebar with the title-bar sidebar button or **View → Hide Sidebar** (`Cmd+B`) to give the plugin editor the full window width. Pluck remembers whether it was hidden.
- **Title-Bar Engine, Input/Output Gain & CPU Meter Controls**: Start/stop the audio engine, adjust pre-plugin **Input Gain** (`-24` to `+24 dB`, independent click-free mute, 1-click **Auto** strum calibration, 3 saved **Guitar Slots**, peak-hold + `-18…-12 dBFS` sweet-spot meter, and hardware clip warning), adjust post-plugin **Output Gain** (`-∞` to `+12 dB`, zero added latency, click-free mute, live post-gain meter), right-click either button for quick actions, `⌥`-click or double-click either slider to reset to `0 dB`, and monitor real-time Audio DSP load (`CPU` mini bar + `%`, color-coded thresholds, hover breakdown, and click-to-reset peak/overloads) directly from the title bar, even while the sidebar is hidden.
- **MIDI Control, Learn & Bluetooth MIDI**: Plug-and-play MIDI 1.0 forwarding to Helix Native and Helix Stadium Native from USB, 5-pin, Bluetooth LE pedals, and the virtual **`Pluck`** port — managed from a calm title-bar **MIDI** pill and a floating, full-screen-compatible **MIDI** panel (`Shift+Cmd+M`). Includes an icon-only **Bluetooth MIDI…** button, **Pluck Control** MIDI Learn (**Output Mute** = `CC 102`, **Input Mute** = `CC 106`, **Full-Screen Helix** = `CC 103`, **Start / Stop Engine** = `CC 104`, **Bypass Plugin** = `CC 105` on Ch 1 by default, with **Toggle** on any CC value `0–127`, **Press ≥ 64**, **Follow / Hold**, optional **Also → Helix** pass-through, and **Reset to Defaults**), and a live **Monitor** with **Export .txt…** and **Test MIDI** sender.
- **Startup & Auto-Reconnect Settings (`Cmd+,`)**: Optional **Open in Full Screen** (native macOS full screen preserving sidebar state) and **Auto-Start Engine** (starts once the plugin loads, waits for saved devices, skips built-in feedback risk), plus **Auto-Reconnect Audio** (on by default; shows disconnected devices as `(Disconnected)`, re-selects them by UID or name when they return, and resumes audio if running).
- **Automatic Updates**: Built-in **Sparkle 2** updater with EdDSA-signed releases, daily checks, and **Check for Updates…** in the menu bar — saves your plugin state cleanly before relaunching.

---

## Prerequisites

- **macOS**: 12.0 (Monterey) or later
- **Audio Plugin**: Line 6 Helix Native and/or Line 6 Helix Stadium Native Audio Unit (`.component`) installed on your system.
- **Xcode**: Xcode 14 or later if building from source (the Command Line Tools alone are not enough).

---

## Installation (Pre-built Release)

Official releases are **Developer ID signed, notarized, Universal binaries** (Apple Silicon & Intel):

1. Download the latest `Pluck-<version>.dmg` from the [Releases](https://github.com/filiptepper/Pluck/releases) page.
2. Open the `.dmg` and drag `Pluck.app` into `/Applications`.
3. Launch **Pluck** and grant Microphone access when prompted (required by macOS to read your guitar audio interface).

### Troubleshooting: Silent Input After Updating
If you get no input signal after replacing `Pluck.app` (especially with locally built / unsigned builds), toggle **System Settings -> Privacy & Security -> Microphone -> Pluck** off and back on, or run:
```bash
tccutil reset Microphone pl.tepper.Pluck
```

---

## Quick Start (Build & Run from Source)

Pluck does not track bulky `.xcodeproj` bundles in Git. Instead, it generates a clean project on build.

1. **Clone the repository**:
   ```bash
   git clone https://github.com/filiptepper/Pluck.git
   cd Pluck
   ```

2. **Generate the Xcode project**:
   ```bash
   make generate
   ```

3. **Build the application**:
   ```bash
   make build
   ```

4. **Run the test suite**:
   ```bash
   make test
   ```

5. **Run the application**:
   ```bash
   make run
   ```

---

## Architecture

Pluck automatically picks the lowest-latency path for the selected routing:

### Single-Device Direct Mode
When input and output share the same non-multi-output device and sample rate, Pluck skips the ring buffer entirely and runs full-duplex inside a single `AVAudioEngine` IO cycle:

```
[ Guitar Audio Interface (Input) ]
                │
                ▼
[ AVAudioEngine.inputNode ] (Native N-ch Hardware Format)
                │
                ▼
[ InputChannelSelectAudioUnit ] (Zero-Latency Mono Extract)
                │
                ▼
[ InputGainAudioUnit ] (Zero-Latency Pre-Plugin Gain + Pre/Post Metering)
                │
                ▼
[ Line 6 Helix Native / Helix Stadium Native AU ] (Stereo Processing)
                │
                ▼
[ RampedGainAudioUnit ] (Zero-Latency Post-Plugin Gain)
                │
                ▼
[ AVAudioEngine OutputNode ] (Multi-Channel Mirroring)
                │
                ▼
[ Guitar Audio Interface (Output) ]
```

### Dual-Device / Multi-Output Buffered Mode
`AVAudioEngine` attaches directly to a single hardware output device. To capture from a separate physical guitar interface without creating system-wide aggregate devices (or if direct duplex setup fails), Pluck falls back cleanly to the buffered path:

```
[ Guitar Audio Interface ]
           │
           ▼
[ CoreAudio AUHAL Input Capturer ] (Element 1, Output Scope)
           │
           ▼
[ Lock-Free Atomic SPSC Ring Buffer ] (Power-of-2, Memory Barriers)
           │
           ▼
[ AVAudioSourceNode ]
           │
           ▼
[ InputGainAudioUnit ] (Zero-Latency Pre-Plugin Gain + Pre/Post Metering)
           │
           ▼
[ Line 6 Helix Native / Helix Stadium Native AU ] (Stereo Processing)
           │
           ▼
[ RampedGainAudioUnit ] (Zero-Latency Post-Plugin Gain)
           │
           ▼
[ AVAudioEngine OutputNode ] (Multi-Channel Mirroring)
           │
           ▼
[ Headphones / Monitors ]
```

1. **Input Stage:** An `AUHAL` audio unit attaches directly to the selected hardware input device on Element 1. It extracts the chosen mono input channel and writes incoming samples into a lock-free single-producer single-consumer ring buffer.
2. **Buffering & Drift:** The ring buffer uses monotonic atomic counters (C11 `stdatomic` with acquire/release ordering) with wrap-around masking. When independent hardware clocks drift, an adaptive latency window adjusts read pointers without stalling audio.
3. **Processing & Output:** `AVAudioSourceNode` pulls samples from the ring buffer, feeding them into `AVAudioEngine`. Audio passes through the active Line 6 Audio Unit (Helix Native or Helix Stadium Native), through volume/metering taps, and into the hardware output device.

---

## Keyboard Shortcuts

- **Ctrl + Space**: Toggle Audio Engine (Start / Stop).
- **Cmd + .**: Panic (Stop engine and silence all audio immediately).
- **Cmd + 1**: Switch to Helix Native (when installed).
- **Cmd + 2**: Switch to Helix Stadium Native (when installed).
- **Cmd + B**: Show / Hide Sidebar.
- **Shift + Cmd + M**: Show or hide the floating MIDI panel.
- **Cmd + ,**: Open Settings window.
- **Shift + Opt + Cmd + Up / Down**: Increase / Decrease Input Gain in 1 dB steps (`-24` to `+24 dB`).
- **Shift + Opt + Cmd + 0**: Reset Input Gain to `0.0 dB` (unity).
- **Opt + Cmd + Up / Down**: Increase / Decrease Output Gain in 1 dB steps (`-∞` to `+12 dB`).
- **Opt + Cmd + 0**: Reset Output Gain to `0.0 dB` (unity).

Start/Stop and Panic are also in the **Engine** menu, so their shortcuts work while the sidebar is hidden.

---

## Feedback & Contributing

Found a bug, hit a weird audio interface quirk, or have an idea? Please open an issue on [GitHub Issues](https://github.com/filiptepper/Pluck/issues) — every report helps!

Pull requests are very welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) for guidelines on code style, concurrency rules, and PR workflow.

If Pluck is useful for your playing, you can support development via **Pluck → Donate…** or on [Ko-fi](https://ko-fi.com/filiptepper).

---

## Trademark Disclaimer

Line 6 and Helix are registered trademarks of Yamaha Guitar Group, Inc. Pluck is an independent open-source project and is not affiliated with, endorsed by, or sponsored by Yamaha Guitar Group, Inc. or Line 6.

---

## License

This project is licensed under the MIT License. See the [LICENSE](LICENSE) file for details.
