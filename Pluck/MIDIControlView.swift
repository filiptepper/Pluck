import SwiftUI
import AppKit

/// Calm title-bar MIDI status pill placed on the right side of Pluck's toolbar.
/// Keeps a stable `"MIDI"` label during normal playing (zero toolbar jitter), blinking only the
/// tiny LED dot, and shows persistent text only for `Off`, `Disconnected`, or `Learning…`.
struct TitleBarMIDIPill: View {
    @ObservedObject var midiManager: MIDIManager
    @ObservedObject var panelController: MIDIPanelController
    let isEngineRunning: Bool

    @State private var isHovering = false

    private var pillLabel: String {
        if midiManager.learningAction != nil {
            return "MIDI · Learning…"
        }
        if midiManager.selection == .off {
            return "MIDI · Off"
        }
        if midiManager.disconnectedSelectedDevice != nil {
            return "MIDI · Disconnected"
        }
        return "MIDI"
    }

    private var tooltipTitle: String {
        if let learning = midiManager.learningAction {
            return "Learning \(learning.displayName) — press a pedal"
        }
        if midiManager.selection == .off {
            return "MIDI Off"
        }
        if let disconnected = midiManager.disconnectedSelectedDevice {
            return "\(disconnected.name) Disconnected"
        }
        if let last = midiManager.activityModel.lastEvent {
            return "\(last.message.shortDescription) (\(last.deliveryBadgeLabel))"
        }
        return isEngineRunning ? "MIDI Listening" : "MIDI (Engine Stopped)"
    }

    var body: some View {
        Button {
            panelController.toggle()
        } label: {
            HStack(spacing: 6) {
                TitleBarMIDILedDot(
                    activity: midiManager.activityModel,
                    isMuted: midiManager.selection == .off,
                    isLearning: midiManager.learningAction != nil,
                    isDisconnected: midiManager.disconnectedSelectedDevice != nil
                )
                Text(pillLabel)
                    .font(.system(size: 12, weight: panelController.isVisible ? .semibold : .medium))
                    .foregroundColor(panelController.isVisible || isHovering ? .primary : .secondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(FlatToolbarButtonStyle(
            isHighlighted: isHovering,
            isSelected: panelController.isVisible,
            width: nil
        ))
        .modifier(TitleBarHoverTooltip(
            title: tooltipTitle,
            shortcut: ["⇧", "⌘", "M"],
            isHovering: $isHovering,
            isSuppressed: panelController.isVisible
        ))
        .accessibilityLabel(pillLabel)
        .accessibilityHint("Opens the floating MIDI panel")
    }
}

/// Isolated LED dot observing `MIDIActivityModel` so rapid expression-pedal sweeps
/// never re-render `TitleBarMIDIPill`, `ContentView`, or the hosted plugin editor.
private struct TitleBarMIDILedDot: View {
    @ObservedObject var activity: MIDIActivityModel
    let isMuted: Bool
    let isLearning: Bool
    let isDisconnected: Bool

    private var dotColor: Color {
        if isLearning {
            return .accentColor
        }
        if isMuted {
            return Color.secondary.opacity(0.28)
        }
        if isDisconnected {
            return .orange
        }
        switch activity.activeLEDState {
        case .forwarded:
            return .green
        case .pluckAction:
            return .accentColor
        case .engineStopped:
            return .orange
        case .idle:
            return Color.secondary.opacity(0.42)
        }
    }

    var body: some View {
        Circle()
            .fill(dotColor)
            .frame(width: 7, height: 7)
    }
}

/// Vector Bluetooth rune drawn in official Bluetooth blue (`#0082FC`).
struct BluetoothRuneIcon: View {
    private static let bluetoothBlue = Color(red: 0.0, green: 0.51, blue: 0.99)

    var body: some View {
        BluetoothRuneShape()
            .stroke(Self.bluetoothBlue, style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
            .frame(width: 11, height: 14)
    }
}

private struct BluetoothRuneShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var path = Path()
        // Classic Bluetooth rune: diagonal down-right, back-left lower triangle, spine up, upper triangle, diagonal down-left.
        path.move(to: CGPoint(x: w * 0.12, y: h * 0.28))
        path.addLine(to: CGPoint(x: w * 0.88, y: h * 0.72))
        path.addLine(to: CGPoint(x: w * 0.50, y: h * 0.96))
        path.addLine(to: CGPoint(x: w * 0.50, y: h * 0.04))
        path.addLine(to: CGPoint(x: w * 0.88, y: h * 0.28))
        path.addLine(to: CGPoint(x: w * 0.12, y: h * 0.72))
        return path
    }
}

/// Wider (560 pt), low-height floating MIDI panel with a single-row Inputs header,
/// icon-only Bluetooth MIDI pairing button, `Pluck Control` (MIDI Learn), and `Monitor` (log, `.txt` export & Test MIDI).
struct MIDIPanelView: View {
    @ObservedObject var manager: AudioEngineManager
    @ObservedObject var midiManager: MIDIManager
    let fullScreenController: LaunchFullScreenController?
    @Binding var selectedTab: MIDIPanelTab

    private var statusBadge: (text: String, color: Color) {
        if let disconnected = midiManager.disconnectedSelectedDevice {
            return ("\(disconnected.name) Disconnected", .orange)
        }
        switch midiManager.forwardingState {
        case .off:
            return ("Muted", .secondary)
        case .engineStopped:
            return ("Stopped", .orange)
        case .noPluginMIDI:
            return ("No Plugin MIDI", .orange)
        case .forwarding:
            return ("Forwarding", .green)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Single-row pinned Inputs header
            HStack(spacing: 8) {
                Text("Input")
                    .font(.caption.weight(.medium))
                    .foregroundColor(.secondary)

                Picker("", selection: $midiManager.selection) {
                    Text("All Devices (+ Pluck Virtual)").tag(MIDISelection.allDevices)
                    Text("Pluck (Virtual Only)").tag(MIDISelection.virtualPort)
                    if !midiManager.availableSources.isEmpty {
                        Divider()
                        ForEach(midiManager.availableSources) { source in
                            Text(source.name)
                                .tag(MIDISelection.device(uniqueID: source.uniqueID, name: source.name))
                        }
                    }
                    if let disconnected = midiManager.disconnectedSelectedDevice {
                        Divider()
                        Text("\(disconnected.name) (Disconnected)")
                            .tag(MIDISelection.device(uniqueID: disconnected.uniqueID, name: disconnected.name))
                    }
                    Divider()
                    Text("Off").tag(MIDISelection.off)
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .accessibilityLabel("MIDI Input Source")

                Button {
                    midiManager.showBluetoothMIDIWindow()
                } label: {
                    BluetoothRuneIcon()
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Bluetooth MIDI…")
                .accessibilityLabel("Bluetooth MIDI…")

                Menu {
                    Section("Connected") {
                        if midiManager.availableSources.isEmpty {
                            Text("No hardware MIDI devices")
                        } else {
                            ForEach(midiManager.availableSources) { source in
                                Text("● \(source.name)")
                            }
                        }
                        Text(midiManager.virtualPortReady ? "● Virtual 'Pluck' ready" : "○ Virtual port offline")
                    }
                    Divider()
                    Button("Audio MIDI Setup…") {
                        midiManager.openAudioMIDISetup()
                    }
                    Divider()
                    Button("Reset to Defaults") {
                        midiManager.resetMappingsToDefaults()
                    }
                    .disabled(midiManager.controlMappings == MIDIControlBinding.defaultMappings)
                    Button("Clear All Mappings") {
                        midiManager.clearAllMappings()
                    }
                    .disabled(midiManager.controlMappings.isEmpty)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 18, height: 18)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 26, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.18), lineWidth: 1)
                )
                .help("More MIDI options")
                .accessibilityLabel("More MIDI options")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(NSColor.controlBackgroundColor).opacity(0.45))

            Divider()

            // 2-tab bar + live status badge / Learn hint
            HStack(spacing: 8) {
                Picker("", selection: $selectedTab) {
                    Text("Pluck Control").tag(MIDIPanelTab.control)
                    Text("Monitor").tag(MIDIPanelTab.monitor)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 210)

                if midiManager.learningAction != nil {
                    Text("Listening… (Esc to cancel)")
                        .font(.caption.weight(.medium))
                        .foregroundColor(.accentColor)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text(statusBadge.text)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(statusBadge.color.opacity(0.16))
                    .foregroundColor(statusBadge.color)
                    .clipShape(Capsule())
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 8)

            // Active tab body
            Group {
                switch selectedTab {
                case .control:
                    MIDIPluckControlTab(
                        manager: manager,
                        midiManager: midiManager,
                        inputGainModel: manager.inputGainModel,
                        gainModel: manager.outputGainModel,
                        fullScreenController: fullScreenController
                    )
                case .monitor:
                    MIDIMonitorTab(
                        midiManager: midiManager,
                        activity: midiManager.activityModel,
                        isEngineRunning: manager.isRunning,
                        canStartEngine: !manager.isBusy && manager.hasAnySupportedPlugin,
                        onStartEngine: { manager.startEngine() }
                    )
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
        .frame(width: 560)
        .fixedSize(horizontal: true, vertical: true)
    }
}

/// Airy single-line MIDI Learn rows for controlling Pluck itself.
private struct MIDIPluckControlTab: View {
    @ObservedObject var manager: AudioEngineManager
    @ObservedObject var midiManager: MIDIManager
    @ObservedObject var inputGainModel: InputGainModel
    @ObservedObject var gainModel: OutputGainModel
    let fullScreenController: LaunchFullScreenController?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let notice = midiManager.learnReassignedNotice {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.caption2)
                    Text(notice)
                        .font(.caption)
                    Spacer()
                    Button("Dismiss") {
                        midiManager.learnReassignedNotice = nil
                    }
                    .buttonStyle(.plain)
                    .font(.caption2.weight(.semibold))
                }
                .foregroundColor(.orange)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.12))
                .cornerRadius(6)
            }

            VStack(spacing: 0) {
                ForEach(Array(PluckMIDIAction.allCases.enumerated()), id: \.element.id) { index, action in
                    actionRow(action)
                    if index < PluckMIDIAction.allCases.count - 1 {
                        Divider()
                    }
                }
            }
            .background(Color(NSColor.controlBackgroundColor).opacity(0.55))
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )
        }
    }

    private func stateColor(for action: PluckMIDIAction) -> Color {
        switch action {
        case .mute:
            return gainModel.isMuted ? .red : Color.secondary.opacity(0.35)
        case .inputMute:
            return inputGainModel.isMuted ? .red : Color.secondary.opacity(0.35)
        case .fullScreenHelix:
            return (fullScreenController?.isWindowFullScreen == true) ? .accentColor : Color.secondary.opacity(0.35)
        case .toggleEngine:
            return manager.isRunning ? .green : Color.secondary.opacity(0.35)
        case .bypassPlugin:
            return manager.isBypassed ? .orange : Color.secondary.opacity(0.35)
        }
    }

    private func actionRow(_ action: PluckMIDIAction) -> some View {
        let binding = midiManager.controlMappings[action]
        let isLearning = midiManager.learningAction == action

        return HStack(spacing: 8) {
            Circle()
                .fill(stateColor(for: action))
                .frame(width: 8, height: 8)

            Text(action.displayName)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(isLearning ? "Press pedal…" : (binding?.displayLabel ?? "Not mapped"))
                .font(.system(size: 11, design: binding != nil && !isLearning ? .monospaced : .default))
                .foregroundColor(binding != nil || isLearning ? .primary : .secondary)
                .padding(.horizontal, binding != nil || isLearning ? 7 : 2)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(binding != nil || isLearning ? Color.secondary.opacity(0.15) : Color.clear)
                )

            if let binding, !isLearning {
                if binding.kind != .programChange {
                    Picker("", selection: Binding(
                        get: { binding.triggerMode },
                        set: { midiManager.setTriggerMode($0, for: action) }
                    )) {
                        ForEach(MIDITriggerMode.modes(for: binding.kind), id: \.self) { mode in
                            Text(mode.label(for: binding.kind)).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 88)
                    .help("Trigger mode: Toggle (any CC value), Press ≥ 64 (ignores momentary 0 release), or Follow / Hold.")
                }

                Button {
                    midiManager.setPassThrough(!binding.passThroughToHelix, for: action)
                } label: {
                    Text("Also → Helix")
                        .font(.system(size: 11, weight: binding.passThroughToHelix ? .semibold : .regular))
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                        .background(binding.passThroughToHelix ? Color.accentColor.opacity(0.16) : Color.clear)
                        .foregroundColor(binding.passThroughToHelix ? .accentColor : .secondary)
                        .cornerRadius(4)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .strokeBorder(
                                    binding.passThroughToHelix ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.15),
                                    lineWidth: 1
                                )
                        )
                }
                .buttonStyle(.plain)
                .help(binding.passThroughToHelix
                    ? "Also forwarding this message to Helix (click to consume only in Pluck)"
                    : "Consumed by Pluck only (click to also forward to Helix)")
            }

            Button(isLearning ? "Cancel" : "Learn") {
                if isLearning {
                    midiManager.cancelLearn()
                } else {
                    midiManager.beginLearn(for: action)
                }
            }
            .controlSize(.small)

            if binding != nil {
                Button {
                    midiManager.setBinding(nil, for: action)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.secondary)
                        .frame(width: 18, height: 20)
                }
                .buttonStyle(.plain)
                .help("Clear mapping")
                .accessibilityLabel("Clear \(action.displayName) mapping")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
        .background(isLearning ? Color.accentColor.opacity(0.1) : Color.clear)
        .help(action.helpText)
    }
}

/// Rolling MIDI log with Clear / Copy / Export .txt… and a single-row Test MIDI bar.
private struct MIDIMonitorTab: View {
    @ObservedObject var midiManager: MIDIManager
    @ObservedObject var activity: MIDIActivityModel
    let isEngineRunning: Bool
    let canStartEngine: Bool
    let onStartEngine: () -> Void

    private enum CustomMessageKind: String, CaseIterable, Identifiable {
        case cc = "CC"
        case pc = "PC"
        var id: String { rawValue }
    }

    @State private var testChannel: Int = 1
    @State private var customKind: CustomMessageKind = .cc
    @State private var customNumberText: String = "102"
    @State private var customValueText: String = "127"
    @State private var copiedFeedback: Bool = false
    @State private var exportedFeedback: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Log box
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Text("LIVE LOG")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(.secondary)

                    if !isEngineRunning {
                        Button("Start Engine") {
                            onStartEngine()
                        }
                        .controlSize(.mini)
                        .disabled(!canStartEngine)
                        .help("Start the audio engine so MIDI reaches Helix")
                    }

                    Spacer()

                    Button("Clear") {
                        activity.clear()
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundColor(activity.recentEvents.isEmpty ? Color.secondary.opacity(0.4) : .secondary)
                    .disabled(activity.recentEvents.isEmpty)

                    Button(copiedFeedback ? "Copied" : "Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(activity.formatLogForCopy(), forType: .string)
                        copiedFeedback = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                            copiedFeedback = false
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundColor(activity.recentEvents.isEmpty ? Color.secondary.opacity(0.4) : .secondary)
                    .disabled(activity.recentEvents.isEmpty)

                    Button(exportedFeedback ? "Saved .txt" : "Export .txt…") {
                        midiManager.exportLogToTextFile { didSave in
                            guard didSave else { return }
                            exportedFeedback = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                                exportedFeedback = false
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.medium))
                    .foregroundColor(activity.recentEvents.isEmpty ? Color.secondary.opacity(0.4) : .accentColor)
                    .disabled(activity.recentEvents.isEmpty)
                    .help("Save MIDI log as a plain-text .txt file")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(NSColor.controlBackgroundColor).opacity(0.65))

                Divider()

                if activity.recentEvents.isEmpty {
                    Text("No MIDI events yet — press a pedal, send to 'Pluck', or use Test MIDI below.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 132)
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(activity.recentEvents) { entry in
                                monitorRow(entry)
                                Divider()
                            }
                        }
                    }
                    .frame(minHeight: 132, maxHeight: 176)
                }
            }
            .background(Color(NSColor.controlBackgroundColor).opacity(0.4))
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )

            // Single-row Test MIDI bar
            HStack(spacing: 6) {
                Button("◀ Snap") {
                    midiManager.sendPrevSnapshotTest(channel: testChannel)
                }
                .controlSize(.small)
                .disabled(!isEngineRunning)
                .help("Send Helix Previous Snapshot (CC 69 = 9)")

                Button("▶ Snap") {
                    midiManager.sendNextSnapshotTest(channel: testChannel)
                }
                .controlSize(.small)
                .disabled(!isEngineRunning)
                .help("Send Helix Next Snapshot (CC 69 = 8)")

                Divider()
                    .frame(height: 16)

                Text("Ch")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Picker("", selection: $testChannel) {
                    ForEach(1...16, id: \.self) { ch in
                        Text("\(ch)").tag(ch)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 50)

                Picker("", selection: $customKind) {
                    ForEach(CustomMessageKind.allCases) { kind in
                        Text(kind.rawValue).tag(kind)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 54)

                TextField("0-127", text: $customNumberText)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .font(.system(.caption, design: .monospaced))
                    .frame(width: 44)

                if customKind == .cc {
                    Text("=")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    TextField("0-127", text: $customValueText)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .font(.system(.caption, design: .monospaced))
                        .frame(width: 44)
                }

                Button("Send") {
                    if let message = customMessage {
                        midiManager.sendTestMessage(message)
                    }
                }
                .controlSize(.small)
                .disabled(customMessage == nil || (!isEngineRunning && matchedPluckControl == nil))
                .help(sendButtonHelp)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color(NSColor.controlBackgroundColor).opacity(0.55))
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
            )
        }
    }

    private func monitorRow(_ entry: MIDIMonitorEntry) -> some View {
        HStack(spacing: 8) {
            Text(entry.compactTimestamp)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundColor(.secondary)

            Text(entry.sourceName)
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)
                .frame(maxWidth: 112, alignment: .leading)

            Text(entry.message.shortDescription)
                .font(.system(size: 11, design: .monospaced))
                .lineLimit(1)

            if let hint = entry.message.helixHint {
                Text("· \(hint)")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Text(entry.deliveryBadgeLabel)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(deliveryColor(entry.delivery).opacity(0.16))
                .foregroundColor(deliveryColor(entry.delivery))
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .help(entry.message.detailTooltip)
    }

    private func deliveryColor(_ status: MIDIDeliveryStatus) -> Color {
        switch status {
        case .forwarded:
            return .green
        case .pluckControl, .pluckAndHelix, .learned:
            return .accentColor
        case .engineStopped, .noPluginMIDI:
            return .orange
        case .muted, .pluckConsumedRelease:
            return .secondary
        }
    }

    private static func parseDataByte(_ text: String) -> UInt8? {
        guard let value = Int(text.trimmingCharacters(in: .whitespaces)), (0...127).contains(value) else {
            return nil
        }
        return UInt8(value)
    }

    private var customMessage: MIDIMessage? {
        guard let number = Self.parseDataByte(customNumberText) else { return nil }
        switch customKind {
        case .cc:
            guard let value = Self.parseDataByte(customValueText) else { return nil }
            return .controlChange(channel: testChannel, controller: number, value: value)
        case .pc:
            return .programChange(channel: testChannel, program: number)
        }
    }

    private var matchedPluckControl: (action: PluckMIDIAction, binding: MIDIControlBinding)? {
        customMessage.flatMap { midiManager.matchedPluckControl(for: $0) }
    }

    private var sendButtonHelp: String {
        guard let message = customMessage else {
            return "Enter whole numbers from 0 to 127"
        }
        if let match = matchedPluckControl {
            if match.binding.evaluate(message) == MIDITriggerIntent.none {
                let modeLabel = match.binding.triggerMode.label(for: match.binding.kind)
                return "Triggers \(match.action.displayName) in \(modeLabel) mode at value ≥ 64 (e.g. 127)"
            }
            return "Trigger Pluck: \(match.action.displayName)"
        }
        if !isEngineRunning {
            return "Start the audio engine to send MIDI to Helix"
        }
        return "Send this message to Helix"
    }
}
