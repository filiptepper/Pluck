import SwiftUI
import AppKit

/// Flat icon button for the window's title bar.
///
/// It is drawn without a bezel or Liquid Glass capsule, with a soft rounded highlight on
/// hover and press, and shows a styled tooltip with its keyboard shortcut shortly after the
/// pointer rests on it, instead of the system tooltip's long delay.
struct TitleBarIconButton: View {
    /// SF Symbol name for the icon.
    let systemImage: String
    /// Tooltip and accessibility label.
    let title: String
    /// Keys of the shortcut that does the same thing, drawn as keycaps in the tooltip.
    let shortcut: [String]
    /// Icon colour while the pointer is not over the button; `nil` uses the secondary colour.
    var tint: Color? = nil
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    private var iconColor: Color {
        if let tint { return tint }
        return isHovering && isEnabled ? .primary : .secondary
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .regular))
                .foregroundColor(iconColor)
                .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(FlatToolbarButtonStyle(isHighlighted: isHovering && isEnabled))
        .modifier(TitleBarHoverTooltip(title: title, shortcut: shortcut, isHovering: $isHovering))
        .accessibilityLabel(title)
    }
}

/// Flat text button for the window's title bar, in the same style as `TitleBarIconButton`.
/// A selected button keeps a soft highlight and full-strength text, like the active item of
/// a segmented control.
struct TitleBarTextButton: View {
    /// Text shown on the button.
    let label: String
    /// Tooltip title and accessibility label.
    let title: String
    /// Keys of the shortcut that does the same thing, drawn as keycaps in the tooltip.
    let shortcut: [String]
    var isSelected = false
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    private var textColor: Color {
        isSelected || (isHovering && isEnabled) ? .primary : .secondary
    }

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                .foregroundColor(textColor)
                .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(FlatToolbarButtonStyle(isHighlighted: isHovering && isEnabled,
                                            isSelected: isSelected,
                                            width: nil))
        .modifier(TitleBarHoverTooltip(title: title, shortcut: shortcut, isHovering: $isHovering))
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Title-bar buttons that switch between the installed Line 6 plugins (⌘1, ⌘2), in the flat
/// style of the sidebar and engine buttons. The active plugin's button stays highlighted.
struct PluginSwitcherButtons: View {
    @ObservedObject var manager: AudioEngineManager

    var body: some View {
        HStack(spacing: 2) {
            ForEach(manager.availablePlugins) { plugin in
                TitleBarTextButton(label: plugin.shortName,
                                   title: plugin.displayName,
                                   shortcut: ["⌘", String(plugin.menuShortcutKey)],
                                   isSelected: manager.selectedPlugin == plugin) {
                    manager.selectPlugin(plugin)
                }
            }
        }
        .disabled(manager.isBusy)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Active Line 6 Plugin")
    }
}

/// Title-bar button that collapses and expands the main window's sidebar (⌘B).
struct SidebarToggleButton: View {
    /// Whether the sidebar is currently collapsed; toggled by the button.
    @Binding var isCollapsed: Bool

    var body: some View {
        TitleBarIconButton(systemImage: "sidebar.left",
                           title: isCollapsed ? "Show Sidebar" : "Hide Sidebar",
                           shortcut: ["⌘", "B"]) {
            isCollapsed.toggle()
        }
    }
}

/// Title-bar button that starts and stops the audio engine (⌃Space), mirroring the
/// sidebar's Start/Stop Engine button. The stop icon is red while the engine runs.
struct EngineToggleButton: View {
    @ObservedObject var manager: AudioEngineManager

    var body: some View {
        TitleBarIconButton(systemImage: manager.isRunning ? "stop.fill" : "play.fill",
                           title: manager.isRunning ? "Stop Engine" : "Start Engine",
                           shortcut: ["⌃", "Space"],
                           tint: manager.isRunning ? .red : nil) {
            if manager.isRunning {
                manager.stopEngine()
            } else {
                manager.startEngine()
            }
        }
        .disabled(manager.isBusy || !manager.hasAnySupportedPlugin)
    }
}

/// Shared title-bar pill label for Input Gain and Output Gain buttons.
private struct GainToolbarPillLabel: View {
    let iconName: String
    let isMuted: Bool
    let badgeText: String?
    let isBoosted: Bool
    let foregroundColor: Color

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: iconName)
                .font(.system(size: 13, weight: .regular))
            if isMuted {
                Text("Muted")
                    .font(.system(size: 10.5, weight: .semibold))
            } else if let badge = badgeText {
                Text(badge)
                    .font(.system(size: 10.5, weight: isBoosted ? .semibold : .medium, design: .monospaced))
            }
        }
        .foregroundColor(foregroundColor)
    }
}

/// Shared dB scale row beneath gain sliders with a positioned `0 dB` unity marker.
private struct GainSliderScaleRow: View {
    let minLabel: String
    let maxLabel: String
    let unityPosition: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Text(minLabel)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("0 dB")
                    .position(x: geo.size.width * unityPosition, y: 6)
                Text(maxLabel)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.system(size: 10, design: .monospaced))
            .foregroundColor(.secondary)
        }
        .frame(height: 12)
    }
}

/// Title-bar button that opens the pre-Helix Input Gain popover. Observes `InputGainModel`
/// directly so dragging the slider does not re-render `ContentView` or the hosted plugin editor.
struct InputGainButton: View {
    @ObservedObject var gainModel: InputGainModel
    let meterModel: AudioMeterModel
    let isEngineRunning: Bool
    let hasAcousticFeedbackRisk: Bool

    @State private var isPopoverPresented = false
    @State private var isHovering = false

    private var iconName: String {
        gainModel.isMuted ? "mic.slash.fill" : "mic.fill"
    }

    private var badgeText: String? {
        InputGain.compactBadge(gainModel.gainDB)
    }

    private var isBoosted: Bool {
        !gainModel.isMuted && InputGain.isBoosted(gainModel.gainDB)
    }

    private var foregroundColor: Color {
        if gainModel.isMuted { return .red }
        if isBoosted { return .orange }
        return (isHovering || isPopoverPresented) ? .primary : .secondary
    }

    private var tooltipTitle: String {
        if gainModel.isMuted {
            return "Input Gain (Muted)"
        }
        return "Input Gain (\(InputGain.formattedDB(gainModel.gainDB)))"
    }

    var body: some View {
        Button {
            isPopoverPresented.toggle()
        } label: {
            GainToolbarPillLabel(
                iconName: iconName,
                isMuted: gainModel.isMuted,
                badgeText: badgeText,
                isBoosted: isBoosted,
                foregroundColor: foregroundColor
            )
        }
        .buttonStyle(FlatToolbarButtonStyle(isHighlighted: isHovering,
                                            isSelected: isPopoverPresented,
                                            width: (!gainModel.isMuted && badgeText == nil) ? 30 : nil,
                                            horizontalPadding: 7))
        .contextMenu {
            Button(gainModel.isMuted ? "Unmute Input" : "Mute Input") {
                gainModel.toggleMute()
            }
            Button("Reset Input Gain (0 dB)") {
                gainModel.reset()
            }
            .disabled(InputGain.isUnity(gainModel.gainDB))
            Button("Auto-Calibrate Input…") {
                isPopoverPresented = true
                gainModel.beginCalibration()
            }
            .disabled(!isEngineRunning)
            Divider()
            ForEach(gainModel.slots) { slot in
                if let saved = slot.gainDB {
                    Button("\(slot.name) (\(InputGain.formattedDB(saved)))") {
                        gainModel.applySlot(slot.id)
                    }
                }
            }
            Menu("Save Current to…") {
                ForEach(gainModel.slots) { slot in
                    Button(slot.name) {
                        gainModel.saveCurrentGain(toSlot: slot.id)
                    }
                }
            }
        }
        .modifier(TitleBarHoverTooltip(
            title: tooltipTitle,
            shortcut: ["⇧", "⌥", "⌘", "↑↓"],
            isHovering: $isHovering,
            isSuppressed: isPopoverPresented
        ))
        .accessibilityLabel("Input Gain")
        .accessibilityValue(gainModel.isMuted ? "Muted, \(InputGain.formattedDB(gainModel.gainDB))" : InputGain.formattedDB(gainModel.gainDB))
        .popover(isPresented: $isPopoverPresented, arrowEdge: .bottom) {
            InputGainPopover(
                gainModel: gainModel,
                meterModel: meterModel,
                isEngineRunning: isEngineRunning,
                hasAcousticFeedbackRisk: hasAcousticFeedbackRisk
            )
        }
    }
}

/// Compact popover for adjusting pre-Helix input gain (-24 to +24 dB), independent click-free
/// Input Mute, 1-click Auto-Calibration, 3 Guitar Slots, and live peak-hold/sweet-spot IN meter.
private struct InputGainPopover: View {
    @ObservedObject var gainModel: InputGainModel
    let meterModel: AudioMeterModel
    let isEngineRunning: Bool
    let hasAcousticFeedbackRisk: Bool

    @State private var renamingSlotID: Int? = nil
    @State private var renameDraft: String = ""

    private var sliderBinding: Binding<Double> {
        Binding(
            get: { InputGain.sliderPosition(for: gainModel.gainDB) },
            set: { gainModel.setGainDB(InputGain.db(fromSliderPosition: $0), persist: false) }
        )
    }

    private var isBoosted: Bool {
        InputGain.isBoosted(gainModel.gainDB)
    }

    private var showFeedbackGuard: Bool {
        hasAcousticFeedbackRisk && isBoosted
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Text("Input Gain")
                    .font(.headline)

                Spacer()

                Text(InputGain.formattedDB(gainModel.gainDB))
                    .font(.system(.callout, design: .monospaced).weight(.semibold))
                    .foregroundColor(gainModel.isMuted ? .red : (isBoosted ? .orange : .primary))

                Button(gainModel.isMuted ? "Unmute" : "Mute") {
                    gainModel.toggleMute()
                }
                .controlSize(.small)
                .tint(gainModel.isMuted ? .red : nil)
                .help(gainModel.isMuted
                    ? "Restore input signal into Helix"
                    : "Click-free input mute (keeps Helix tails ringing out)")

                Button("0 dB") {
                    gainModel.reset()
                }
                .controlSize(.small)
                .disabled(InputGain.isUnity(gainModel.gainDB))
                .help("Reset input gain to unity (⇧⌥⌘0)")
            }

            if showFeedbackGuard {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundColor(.orange)
                    Text("Feedback risk while boosted on built-in mic")
                        .font(.caption2.weight(.medium))
                        .foregroundColor(.orange)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button("0 dB") {
                        gainModel.reset()
                    }
                    .controlSize(.mini)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.12))
                .cornerRadius(6)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
                )
            }

            VStack(spacing: 4) {
                ResettableGainSlider(
                    value: sliderBinding,
                    accessibilityLabel: "Input Gain",
                    accessibilityValue: InputGain.formattedDB(gainModel.gainDB),
                    onReset: { gainModel.reset() },
                    onCommit: { gainModel.persistCurrentGain() }
                )
                .frame(height: 20)

                GainSliderScaleRow(
                    minLabel: "-24 dB",
                    maxLabel: "+24 dB",
                    unityPosition: InputGain.unitySliderPosition
                )
            }

            // Auto-Calibration row
            HStack(spacing: 8) {
                if case .listening(let secondsRemaining) = gainModel.calibrationState {
                    HStack(spacing: 5) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("Listening \(secondsRemaining)s…")
                            .font(.caption.weight(.medium))
                            .foregroundColor(.accentColor)
                    }
                    Spacer()
                    Button("Cancel") {
                        gainModel.cancelCalibration()
                    }
                    .controlSize(.small)
                } else {
                    Button("Auto") {
                        gainModel.beginCalibration()
                    }
                    .controlSize(.small)
                    .disabled(!isEngineRunning)
                    .help(isEngineRunning
                        ? "Strum hard for 3 s to set raw peak to -12 dBFS (works while muted)"
                        : "Start the audio engine to auto-calibrate input gain")

                    Text("Target: -12 dBFS peak")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    Spacer()
                }
            }

            switch gainModel.calibrationState {
            case .succeeded(let message):
                calibrationNoticeBanner(message: message, color: .green)
            case .failed(let message):
                calibrationNoticeBanner(message: message, color: .orange)
            case .idle, .listening:
                EmptyView()
            }

            // Compact 3-slot Guitar Presets
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    ForEach(gainModel.slots) { slot in
                        guitarSlotPill(slot)
                    }
                }

                if let editingID = renamingSlotID {
                    HStack(spacing: 6) {
                        TextField("Slot name", text: $renameDraft, onCommit: {
                            gainModel.renameSlot(editingID, to: renameDraft)
                            renamingSlotID = nil
                        })
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .font(.caption)

                        Button("Save") {
                            gainModel.renameSlot(editingID, to: renameDraft)
                            renamingSlotID = nil
                        }
                        .controlSize(.small)

                        Button("Cancel") {
                            renamingSlotID = nil
                        }
                        .controlSize(.small)
                    }
                }
            }

            Divider()

            InputLevelMeterRow(
                model: meterModel,
                isEngineRunning: isEngineRunning,
                isMuted: gainModel.isMuted,
                isBoosted: isBoosted
            )

            Text("⇧⌥⌘↑ / ⇧⌥⌘↓ adjust 1 dB · ⌥-click or ⇧⌥⌘0 resets")
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .padding(14)
        .frame(width: 288)
        .onDisappear {
            gainModel.persistCurrentGain()
        }
    }

    private func calibrationNoticeBanner(message: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Text(message)
                .font(.caption2.weight(.medium))
                .foregroundColor(color)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button {
                gainModel.dismissCalibrationNotice()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss calibration notice")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(color.opacity(0.12))
        .cornerRadius(6)
    }

    private func guitarSlotPill(_ slot: GuitarInputSlot) -> some View {
        let isSaved = slot.gainDB != nil
        let isActive = isSaved && gainModel.activeSlotID == slot.id

        return Button {
            if isSaved {
                gainModel.applySlot(slot.id)
            } else {
                gainModel.saveCurrentGain(toSlot: slot.id)
            }
        } label: {
            VStack(spacing: 1) {
                Text(slot.name)
                    .font(.system(size: 10, weight: isActive ? .semibold : .medium))
                    .lineLimit(1)
                Text(slot.gainDB.map { InputGain.compactBadge($0) ?? "0 dB" } ?? "Save")
                    .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                    .foregroundColor(isActive ? .accentColor : .secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .padding(.horizontal, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isActive ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        isActive ? Color.accentColor.opacity(0.55) : Color.primary.opacity(isSaved ? 0.14 : 0.08),
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
        .help(isSaved
            ? "Apply \(slot.name) (\(InputGain.formattedDB(slot.gainDB!))). Right-click to overwrite, rename, or clear."
            : "Save current gain (\(InputGain.formattedDB(gainModel.gainDB))) to \(slot.name).")
        .contextMenu {
            Button("Save Current (\(InputGain.formattedDB(gainModel.gainDB)))") {
                gainModel.saveCurrentGain(toSlot: slot.id)
            }
            Button("Rename…") {
                renameDraft = slot.name
                renamingSlotID = slot.id
            }
            if isSaved {
                Divider()
                Button("Clear Slot") {
                    gainModel.clearSlot(slot.id)
                }
            }
        }
    }
}

/// Title-bar button that opens the post-Helix Output Gain popover. Observes `OutputGainModel`
/// directly so dragging the slider does not re-render `ContentView` or the hosted plugin editor.
struct OutputVolumeButton: View {
    @ObservedObject var gainModel: OutputGainModel
    let meterModel: AudioMeterModel
    let isEngineRunning: Bool

    @State private var isPopoverPresented = false
    @State private var isHovering = false

    private var iconName: String {
        let db = gainModel.gainDB
        if OutputGain.isMuted(db) { return "speaker.slash.fill" }
        if db < -24.0 { return "speaker.wave.1.fill" }
        if db <= 0.05 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private var badgeText: String? {
        OutputGain.compactBadge(gainModel.gainDB)
    }

    private var isBoosted: Bool {
        OutputGain.isBoosted(gainModel.gainDB)
    }

    private var isMuted: Bool {
        OutputGain.isMuted(gainModel.gainDB)
    }

    private var foregroundColor: Color {
        if isMuted { return .red }
        if isBoosted { return .orange }
        return (isHovering || isPopoverPresented) ? .primary : .secondary
    }

    var body: some View {
        Button {
            isPopoverPresented.toggle()
        } label: {
            GainToolbarPillLabel(
                iconName: iconName,
                isMuted: isMuted,
                badgeText: badgeText,
                isBoosted: isBoosted,
                foregroundColor: foregroundColor
            )
        }
        .buttonStyle(FlatToolbarButtonStyle(isHighlighted: isHovering,
                                            isSelected: isPopoverPresented,
                                            width: (!isMuted && badgeText == nil) ? 30 : nil,
                                            horizontalPadding: 7))
        .contextMenu {
            Button(isMuted ? "Unmute Output" : "Mute Output") {
                gainModel.toggleMute()
            }
            Button("Reset Output Gain (0 dB)") {
                gainModel.reset()
            }
            .disabled(OutputGain.isUnity(gainModel.gainDB))
        }
        .modifier(TitleBarHoverTooltip(
            title: "Output Gain (\(OutputGain.formattedDB(gainModel.gainDB)))",
            shortcut: ["⌥", "⌘", "↑↓"],
            isHovering: $isHovering,
            isSuppressed: isPopoverPresented
        ))
        .accessibilityLabel("Output Gain")
        .accessibilityValue(OutputGain.formattedDB(gainModel.gainDB))
        .popover(isPresented: $isPopoverPresented, arrowEdge: .bottom) {
            OutputVolumePopover(
                gainModel: gainModel,
                meterModel: meterModel,
                isEngineRunning: isEngineRunning
            )
        }
    }
}

/// Compact popover for adjusting post-Helix output gain (-∞ to +12 dB) with a live post-gain Output meter.
private struct OutputVolumePopover: View {
    @ObservedObject var gainModel: OutputGainModel
    let meterModel: AudioMeterModel
    let isEngineRunning: Bool

    private var sliderBinding: Binding<Double> {
        Binding(
            get: { OutputGain.sliderPosition(for: gainModel.gainDB) },
            set: { gainModel.setGainDB(OutputGain.db(fromSliderPosition: $0), persist: false) }
        )
    }

    private var isBoosted: Bool {
        OutputGain.isBoosted(gainModel.gainDB)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Output Gain")
                    .font(.headline)

                Spacer()

                Text(OutputGain.formattedDB(gainModel.gainDB))
                    .font(.system(.callout, design: .monospaced).weight(.semibold))
                    .foregroundColor(gainModel.isMuted ? .red : (isBoosted ? .orange : .primary))

                Button(gainModel.isMuted ? "Unmute" : "Mute") {
                    gainModel.toggleMute()
                }
                .controlSize(.small)
                .tint(gainModel.isMuted ? .red : nil)
                .help(gainModel.isMuted
                    ? "Restore previous output gain level"
                    : "Click-free output mute (keeps engine and Helix MIDI running)")

                Button("0 dB") {
                    gainModel.reset()
                }
                .controlSize(.small)
                .disabled(OutputGain.isUnity(gainModel.gainDB))
                .help("Reset output gain to unity (⌥⌘0)")
            }

            VStack(spacing: 4) {
                ResettableGainSlider(
                    value: sliderBinding,
                    accessibilityLabel: "Output Gain",
                    accessibilityValue: OutputGain.formattedDB(gainModel.gainDB),
                    onReset: { gainModel.reset() },
                    onCommit: { gainModel.persistCurrentGain() }
                )
                .frame(height: 20)

                GainSliderScaleRow(
                    minLabel: "-∞",
                    maxLabel: "+12 dB",
                    unityPosition: OutputGain.unitySliderPosition
                )
            }

            Divider()

            OutputLevelMeterRow(
                model: meterModel,
                isEngineRunning: isEngineRunning,
                isBoosted: isBoosted
            )

            Text("⌥⌘↑ / ⌥⌘↓ adjust 1 dB · ⌥-click or ⌥⌘0 resets")
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .padding(14)
        .frame(width: 268)
        .onDisappear {
            gainModel.persistCurrentGain()
        }
    }
}

/// AppKit-backed slider supporting pro-audio Option-click and double-click reset to `0.0 dB`.
private struct ResettableGainSlider: NSViewRepresentable {
    @Binding var value: Double
    let accessibilityLabel: String
    let accessibilityValue: String
    let onReset: () -> Void
    let onCommit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> ResettableNSSlider {
        let slider = ResettableNSSlider(value: value, minValue: 0.0, maxValue: 1.0, target: context.coordinator, action: #selector(Coordinator.valueChanged(_:)))
        slider.isContinuous = true
        slider.controlSize = .regular
        slider.onReset = {
            context.coordinator.parent.onReset()
        }
        slider.setAccessibilityLabel(accessibilityLabel)
        slider.setAccessibilityValue(accessibilityValue)
        return slider
    }

    func updateNSView(_ slider: ResettableNSSlider, context: Context) {
        context.coordinator.parent = self
        slider.onReset = {
            context.coordinator.parent.onReset()
        }
        if abs(slider.doubleValue - value) > 1e-6 {
            slider.doubleValue = value
        }
        slider.setAccessibilityLabel(accessibilityLabel)
        slider.setAccessibilityValue(accessibilityValue)
    }

    @MainActor
    final class ResettableNSSlider: NSSlider {
        var onReset: (() -> Void)?

        override func mouseDown(with event: NSEvent) {
            if event.modifierFlags.contains(.option) || event.clickCount == 2 {
                onReset?()
                return
            }
            super.mouseDown(with: event)
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: ResettableGainSlider

        init(_ parent: ResettableGainSlider) {
            self.parent = parent
        }

        @objc func valueChanged(_ sender: NSSlider) {
            parent.value = sender.doubleValue
            let eventType = NSApp.currentEvent?.type
            if eventType != .leftMouseDragged && eventType != .leftMouseDown {
                parent.onCommit()
            }
        }
    }
}

/// Flat title-bar Audio DSP load ("CPU") meter showing a mini horizontal load bar and monospace
/// percentage (`~4 Hz` text cadence). Observes `CPUMeterModel` directly so meter updates do not
/// invalidate `ContentView` or the hosted plugin editor.
struct CPUMeterButton: View {
    @ObservedObject var model: CPUMeterModel
    @State private var isHovering = false

    private static let barWidth: CGFloat = 34
    private static let barHeight: CGFloat = 6

    private var barColor: Color {
        switch model.severity {
        case .idle:
            return .secondary
        case .normal:
            return .green
        case .warning:
            return .orange
        case .critical:
            return .red
        }
    }

    private var labelColor: Color {
        switch model.severity {
        case .critical:
            return .red
        case .warning:
            return .orange
        case .idle, .normal:
            return .secondary
        }
    }

    private var valueColor: Color {
        switch model.severity {
        case .critical:
            return .red
        case .warning:
            return .orange
        case .normal:
            return .primary
        case .idle:
            return .secondary
        }
    }

    private var valueWeight: Font.Weight {
        switch model.severity {
        case .critical, .warning:
            return .semibold
        case .idle, .normal:
            return .medium
        }
    }

    private var accessibilityValueText: String {
        guard model.isRunning else { return "Engine stopped" }
        var parts = ["Average \(CPUMeter.formattedPercent(model.displayLoad))", "Peak \(CPUMeter.formattedPercent(model.peakLoad))"]
        if model.overloadCount > 0 {
            let word = model.overloadCount == 1 ? "overload" : "overloads"
            parts.append("\(model.overloadCount) \(word)")
        }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        let fillFraction = CGFloat(CPUMeter.barFill(forLoad: model.barLoad, isRunning: model.isRunning))

        Button {
            if model.isRunning {
                model.clearPeakAndOverloads()
            }
        } label: {
            HStack(spacing: 5) {
                Text("CPU")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(labelColor)

                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.primary.opacity(0.12))

                    if fillFraction > 0 {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(barColor)
                            .frame(width: max(2, Self.barWidth * fillFraction))
                    }
                }
                .frame(width: Self.barWidth, height: Self.barHeight)
                .overlay(
                    RoundedRectangle(cornerRadius: 2)
                        .strokeBorder(model.hasOverloaded ? Color.red.opacity(0.55) : Color.clear, lineWidth: 0.75)
                )

                Text(model.percentText)
                    .font(.system(size: 11, weight: valueWeight, design: .monospaced))
                    .foregroundColor(valueColor)
                    .frame(minWidth: 28, alignment: .trailing)
                    .lineLimit(1)
            }
            .opacity(model.isRunning ? 1.0 : 0.6)
        }
        .buttonStyle(FlatToolbarButtonStyle(isHighlighted: isHovering && model.isRunning,
                                            isSelected: false,
                                            width: nil))
        .modifier(TitleBarHoverTooltip(
            title: model.tooltipText,
            shortcut: [],
            isHovering: $isHovering
        ))
        .accessibilityLabel("Audio DSP Load")
        .accessibilityValue(accessibilityValueText)
        .accessibilityHint(model.isRunning ? "Click to reset peak and overload counter" : "")
    }
}

/// Borderless title-bar button style: no bezel, just a rounded highlight on hover and press,
/// and a steady one while selected.
struct FlatToolbarButtonStyle: ButtonStyle {
    /// Whether to draw the hover highlight.
    var isHighlighted: Bool
    /// Whether the button shows a selected state, like the active segment of a picker.
    var isSelected = false
    /// Fixed width for icon buttons; `nil` sizes the button to its label plus padding.
    var width: CGFloat? = 30
    /// Horizontal padding applied when `width` is `nil`.
    var horizontalPadding: CGFloat = 10

    func makeBody(configuration: Configuration) -> some View {
        let opacity: Double
        if configuration.isPressed {
            opacity = 0.16
        } else if isSelected {
            opacity = isHighlighted ? 0.14 : 0.1
        } else {
            opacity = isHighlighted ? 0.08 : 0
        }
        return configuration.label
            .padding(.horizontal, width == nil ? horizontalPadding : 0)
            .frame(width: width, height: 24)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(opacity))
            )
    }
}

/// Hover tracking plus the quick, styled tooltip shared by the title-bar buttons: the tooltip
/// appears 150 ms after the pointer rests on the button, instead of after the system delay.
struct TitleBarHoverTooltip: ViewModifier {
    let title: String
    let shortcut: [String]
    @Binding var isHovering: Bool
    var isSuppressed = false
    @State private var isTooltipShown = false

    /// How long the pointer must rest on the button before the tooltip appears.
    private static let tooltipDelayNanoseconds: UInt64 = 150_000_000

    private var shouldShow: Bool { isHovering && !isSuppressed }

    func body(content: Content) -> some View {
        content
            .onHover { isHovering = $0 }
            .task(id: shouldShow) {
                guard shouldShow else {
                    isTooltipShown = false
                    return
                }
                try? await Task.sleep(nanoseconds: Self.tooltipDelayNanoseconds)
                if !Task.isCancelled {
                    isTooltipShown = true
                }
            }
            .background(
                TooltipPresenter(isPresented: isTooltipShown) {
                    TooltipLabel(title: title, shortcut: shortcut)
                }
            )
    }
}

/// Tooltip content: a title followed by the keys of its shortcut, each drawn as a keycap.
private struct TooltipLabel: View {
    let title: String
    let shortcut: [String]

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 13))
                .foregroundColor(.primary)
            if !shortcut.isEmpty {
                HStack(spacing: 3) {
                    ForEach(shortcut, id: \.self) { key in
                        Text(key)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.secondary)
                            .padding(.horizontal, key.count > 1 ? 5 : 0)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(Color.primary.opacity(0.1))
                            )
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(NSColor.windowBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .fixedSize()
    }
}

/// Shows `content` in a borderless, click-through child window centred just below the view
/// it is attached to (as a `.background`). A window is used because toolbar content is
/// clipped to the title bar, so an ordinary overlay could not extend below it.
private struct TooltipPresenter<Content: View>: NSViewRepresentable {
    /// Whether the tooltip is visible.
    var isPresented: Bool
    @ViewBuilder var content: () -> Content

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ anchor: NSView, context: Context) {
        if isPresented {
            context.coordinator.show(AnyView(content()), below: anchor)
        } else {
            context.coordinator.hide()
        }
    }

    static func dismantleNSView(_ anchor: NSView, coordinator: Coordinator) {
        coordinator.close()
    }

    /// Owns the tooltip window for one anchor view.
    @MainActor
    final class Coordinator {
        /// Gap between the bottom of the anchor and the top of the tooltip, in points.
        private static var gap: CGFloat { 6 }

        private var panel: NSPanel?
        private var hostingView: NSHostingView<AnyView>?

        /// Shows (or updates) the tooltip centred below `anchor`.
        func show(_ view: AnyView, below anchor: NSView) {
            guard let parent = anchor.window else { return }

            let panel = self.panel ?? makePanel()
            if let hostingView {
                hostingView.rootView = view
            } else {
                let hostingView = NSHostingView(rootView: view)
                panel.contentView = hostingView
                self.hostingView = hostingView
            }
            let size = hostingView?.fittingSize ?? .zero

            let anchorRect = parent.convertToScreen(anchor.convert(anchor.bounds, to: nil))
            var origin = NSPoint(x: anchorRect.midX - size.width / 2,
                                 y: anchorRect.minY - Self.gap - size.height)
            if let visible = (parent.screen ?? NSScreen.main)?.visibleFrame {
                origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - size.width - 4)
            }
            panel.setFrame(NSRect(origin: origin, size: size), display: true)

            if panel.parent !== parent {
                panel.parent?.removeChildWindow(panel)
                parent.addChildWindow(panel, ordered: .above)
            }
            panel.orderFront(nil)
            panel.invalidateShadow()
        }

        /// Hides the tooltip if it is showing.
        func hide() {
            guard let panel else { return }
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }

        /// Detaches and closes the tooltip panel so removed toolbar items don't retain offscreen windows.
        func close() {
            hide()
            panel?.close()
            panel = nil
            hostingView = nil
        }

        private func makePanel() -> NSPanel {
            let panel = NSPanel(contentRect: .zero,
                                styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered,
                                defer: true)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.ignoresMouseEvents = true
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = true
            self.panel = panel
            return panel
        }
    }
}
