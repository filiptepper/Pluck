import SwiftUI
import AppKit

/// Pluck's main window: a collapsible sidebar of engine, routing and performance controls
/// next to the hosted plugin's editor.
struct ContentView: View {
    /// `UserDefaults` key for whether the sidebar is collapsed; shared with the View menu command.
    static let sidebarCollapsedKey = "pluck.isSidebarCollapsed"

    /// Width of the sidebar, including its padding.
    private static let sidebarWidth: CGFloat = 256

    @ObservedObject var manager: AudioEngineManager
    var fullScreenController: LaunchFullScreenController? = nil
    var donationPromptController: DonationPromptController? = nil
    var midiPanelController: MIDIPanelController? = nil

    /// Whether the sidebar is hidden, giving the plugin editor the window's full width.
    /// Persisted so it survives relaunch.
    @AppStorage(ContentView.sidebarCollapsedKey) private var isSidebarCollapsed = false

    var body: some View {
        HStack(spacing: 0) {
            if !isSidebarCollapsed {
                sidebar
                    .transition(.move(edge: .leading))

                Rectangle()
                    .fill(Color(NSColor.separatorColor))
                    .frame(width: 1)
                    .edgesIgnoringSafeArea(.all)
                    .transition(.move(edge: .leading))
            }

            editor
        }
        .frame(minWidth: minWindowWidth, idealWidth: 1580, maxWidth: .infinity, minHeight: editorMinSize.height, idealHeight: 760, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.2), value: isSidebarCollapsed)
        .navigationTitle(manager.windowTitle)
        .modifier(TitleBarToolbar(
            isSidebarCollapsed: $isSidebarCollapsed,
            manager: manager,
            midiPanelController: midiPanelController
        ))
        .background(
            ZStack {
                fullScreenAccessor
                donationPromptAccessor
            }
        )
        .onAppear {
            wirePluckMIDIActions()
            manager.activate()
        }
    }

    private func setSidebarCollapsedWithoutAnimation(_ collapsed: Bool) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            isSidebarCollapsed = collapsed
        }
    }

    private func wirePluckMIDIActions() {
        fullScreenController?.onFullScreenExited = {
            fullScreenController?.handleManualFullScreenExit(setSidebarCollapsed: setSidebarCollapsedWithoutAnimation)
        }
        manager.midiManager.onPluckAction = { action, intent in
            switch action {
            case .mute:
                switch intent {
                case .toggle:
                    manager.outputGainModel.toggleMute()
                case .setOn:
                    manager.outputGainModel.setMuted(true)
                case .setOff:
                    manager.outputGainModel.setMuted(false)
                case .none:
                    break
                }
            case .inputMute:
                switch intent {
                case .toggle:
                    manager.inputGainModel.toggleMute()
                case .setOn:
                    manager.inputGainModel.setMuted(true)
                case .setOff:
                    manager.inputGainModel.setMuted(false)
                case .none:
                    break
                }
            case .fullScreenHelix:
                guard let fullScreenController else { return }
                switch intent {
                case .toggle:
                    fullScreenController.toggleFullScreenHelix(
                        isSidebarCollapsed: isSidebarCollapsed,
                        setSidebarCollapsed: setSidebarCollapsedWithoutAnimation
                    )
                case .setOn:
                    fullScreenController.setFullScreenHelix(
                        true,
                        isSidebarCollapsed: isSidebarCollapsed,
                        setSidebarCollapsed: setSidebarCollapsedWithoutAnimation
                    )
                case .setOff:
                    fullScreenController.setFullScreenHelix(
                        false,
                        isSidebarCollapsed: isSidebarCollapsed,
                        setSidebarCollapsed: setSidebarCollapsedWithoutAnimation
                    )
                case .none:
                    break
                }
            case .toggleEngine:
                switch intent {
                case .toggle:
                    guard !manager.isBusy && manager.hasAnySupportedPlugin else { return }
                    if manager.isRunning {
                        manager.stopEngine()
                    } else {
                        manager.startEngine()
                    }
                case .setOn:
                    guard !manager.isBusy && manager.hasAnySupportedPlugin && !manager.isRunning else { return }
                    manager.startEngine()
                case .setOff:
                    guard manager.isRunning else { return }
                    manager.stopEngine()
                case .none:
                    break
                }
            case .bypassPlugin:
                switch intent {
                case .toggle:
                    manager.isBypassed.toggle()
                case .setOn:
                    manager.isBypassed = true
                case .setOff:
                    manager.isBypassed = false
                case .none:
                    break
                }
            }
        }
    }

    @ViewBuilder
    private var fullScreenAccessor: some View {
        if let fullScreenController {
            LaunchFullScreenAccessor(controller: fullScreenController)
                .frame(width: 0, height: 0)
        }
    }

    @ViewBuilder
    private var donationPromptAccessor: some View {
        if let donationPromptController {
            DonationPromptAccessor(controller: donationPromptController)
                .frame(width: 0, height: 0)
        }
    }

    /// Smallest size of the plugin editor area for the current plugin. The window's minimum
    /// height is this height; the sidebar scrolls when it doesn't fit.
    private var editorMinSize: CGSize {
        manager.hasAnySupportedPlugin ? manager.selectedPlugin.minimumEditorSize : SupportedPlugin.fallbackMinimumEditorSize
    }

    /// The window's minimum width: room for the plugin editor, plus the sidebar when it is shown.
    private var minWindowWidth: CGFloat {
        isSidebarCollapsed ? editorMinSize.width : editorMinSize.width + Self.sidebarWidth + 1
    }

    /// Compact Studio Channel Strip sidebar: live transport, meters, and MIDI on top,
    /// with quiet Audio routing and Buffer controls below.
    private var sidebar: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 10) {
                // 3-Button Studio Transport Bar: Engine Toggle + Bypass + Mute (Panic)
                HStack(spacing: 6) {
                    Button(action: {
                        if manager.isRunning {
                            manager.stopEngine()
                        } else {
                            manager.startEngine()
                        }
                    }) {
                        HStack(spacing: 5) {
                            Image(systemName: manager.isRunning ? "stop.fill" : "play.fill")
                                .font(.system(size: 10, weight: .semibold))
                            Text(manager.isRunning ? "Running" : (manager.engineState == .starting ? "Starting…" : "Start"))
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        .background(engineButtonBackground)
                        .foregroundColor(engineButtonForeground)
                        .cornerRadius(6)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(engineButtonBorder, lineWidth: 1)
                        )
                    }
                    .buttonStyle(PlainButtonStyle())
                    .disabled(manager.isBusy || !manager.hasAnySupportedPlugin)
                    // ⌃Space lives in the Engine menu so it still works while the sidebar is collapsed.
                    .help(manager.isRunning ? "Stop audio engine (⌃Space)" : "Start audio engine (⌃Space)")
                    .accessibilityLabel(manager.isRunning ? "Stop Audio Engine" : "Start Audio Engine")
                    .accessibilityHint("Press Ctrl+Space to toggle audio engine")

                    Button(action: {
                        manager.isBypassed.toggle()
                    }) {
                        Text("Bypass")
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 8)
                            .frame(height: 28)
                            .background(manager.isBypassed ? Color.orange.opacity(0.18) : Color.primary.opacity(0.06))
                            .foregroundColor(manager.isBypassed ? .orange : .primary)
                            .cornerRadius(6)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .strokeBorder(manager.isBypassed ? Color.orange.opacity(0.45) : Color.primary.opacity(0.14), lineWidth: 1)
                            )
                    }
                    .buttonStyle(PlainButtonStyle())
                    .help("Bypass plugin processing")
                    .accessibilityLabel("Bypass Plugin")
                    .accessibilityValue(manager.isBypassed ? "On" : "Off")

                    Button(action: {
                        manager.stopEngine()
                    }) {
                        Text("Panic")
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 8)
                            .frame(height: 28)
                            .background(Color.red.opacity(0.14))
                            .foregroundColor(.red)
                            .cornerRadius(6)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .strokeBorder(Color.red.opacity(0.35), lineWidth: 1)
                            )
                    }
                    .buttonStyle(PlainButtonStyle())
                    // ⌘. lives in the Engine menu so it still works while the sidebar is collapsed.
                    .help("Panic: stop the engine and mute all audio (⌘.)")
                    .accessibilityLabel("Panic: Immediately Stop Engine and Mute All Audio")
                }

                // Conditional Banners & Status (hidden when running cleanly)
                if manager.micPermissionDenied {
                    VStack(alignment: .leading, spacing: 5) {
                        Label("Microphone Access Required", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.orange)
                        Button("Open Privacy Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .font(.caption2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(7)
                    .background(Color.orange.opacity(0.15))
                    .cornerRadius(6)
                }

                if manager.hasAcousticFeedbackRisk {
                    HStack(alignment: .center, spacing: 6) {
                        Image(systemName: "speaker.wave.3.fill")
                            .foregroundColor(.orange)
                            .font(.caption2)
                        Text("Feedback risk — use headphones.")
                            .font(.caption2)
                            .foregroundColor(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color.orange.opacity(0.12))
                    .cornerRadius(6)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(Color.orange.opacity(0.3), lineWidth: 1)
                    )
                }

                if manager.engineState != .running {
                    let isError = manager.engineState.isError
                    Text(manager.statusMessage)
                        .font(.caption2)
                        .foregroundColor(isError ? .red : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(isError ? Color.red.opacity(0.12) : Color.primary.opacity(0.05))
                        .cornerRadius(6)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(isError ? Color.red.opacity(0.30) : Color.primary.opacity(0.08), lineWidth: 1)
                        )
                }

                // Isolated 30 Hz Studio VU Meters
                LevelMeterView(
                    model: manager.meterModel,
                    inputGainModel: manager.inputGainModel,
                    outputGainModel: manager.outputGainModel
                )

                // Audio Routing Section
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 1)

                VStack(alignment: .leading, spacing: 7) {
                    Text("AUDIO")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.secondary)

                    HStack(spacing: 6) {
                        Text("IN")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundColor(.secondary)
                            .frame(width: 24, alignment: .leading)

                        Picker("", selection: $manager.selectedInputDevice) {
                            if let disconnected = manager.disconnectedInputDevice {
                                Text("\(disconnected.name) (Disconnected)").tag(nil as AudioDevice?)
                                Divider()
                            } else {
                                Text("None").tag(nil as AudioDevice?)
                            }
                            ForEach(manager.availableDevices.filter { $0.inputChannels > 0 }, id: \.self) { dev in
                                Text(dev.name).tag(dev as AudioDevice?)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("Input Device")

                        Picker("", selection: $manager.selectedInputChannel) {
                            if let channels = manager.selectedInputDevice?.inputChannels, channels > 0 {
                                ForEach(0..<channels, id: \.self) { ch in
                                    Text("#\(ch + 1)").tag(ch)
                                }
                            } else {
                                Text("—").tag(0)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 52)
                        .accessibilityLabel("Input Channel")
                        .help("Input Channel")
                    }

                    HStack(spacing: 6) {
                        Text("OUT")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundColor(.secondary)
                            .frame(width: 24, alignment: .leading)

                        Picker("", selection: $manager.selectedOutputDevice) {
                            if let disconnected = manager.disconnectedOutputDevice {
                                Text("\(disconnected.name) (Disconnected)").tag(nil as AudioDevice?)
                                Divider()
                            } else {
                                Text("None").tag(nil as AudioDevice?)
                            }
                            ForEach(manager.availableDevices.filter { $0.outputChannels > 0 }, id: \.self) { dev in
                                Text(dev.name).tag(dev as AudioDevice?)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("Output Device")
                    }
                }

                // Buffer Size / Latency Section
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 1)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Text("BUFFER")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.secondary)

                        if let mode = manager.activeTransportMode {
                            Text(mode.badgeText)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundColor(mode.isDirect ? .green : .secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(
                                    Capsule()
                                        .fill(mode.isDirect ? Color.green.opacity(0.14) : Color.secondary.opacity(0.14))
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(mode.isDirect ? Color.green.opacity(0.32) : Color.secondary.opacity(0.25), lineWidth: 0.5)
                                )
                                .lineLimit(1)
                                .accessibilityLabel("Audio Path: \(mode.badgeText)")
                                .help(mode.diagnosticsText)
                        }

                        Spacer(minLength: 4)

                        if let latencyMs = manager.estimatedRoundTripLatencyMs {
                            let sampleRate = manager.activeSampleRate ?? manager.selectedOutputDevice?.sampleRate ?? 48000
                            let sampleRateText = Self.formatSampleRateKHz(sampleRate)
                            let pluginMs = manager.pluginLatencyMs ?? 0.0
                            Text(String(format: "%.1f ms · %@ kHz", latencyMs, sampleRateText))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .help(String(format: "Estimated round-trip latency: %.2f ms (plugin: %.2f ms)", latencyMs, pluginMs))
                        }
                    }

                    HStack(spacing: 2) {
                        ForEach(AudioEngineManager.availableBufferSizes, id: \.self) { size in
                            let isSelected = manager.selectedBufferSize == size
                            Button(action: {
                                manager.selectedBufferSize = size
                            }) {
                                Text("\(size)")
                                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular, design: .monospaced))
                                    .foregroundColor(isSelected ? .white : .secondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 3)
                                    .background(isSelected ? Color.accentColor : Color.clear)
                                    .cornerRadius(4)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PlainButtonStyle())
                            .accessibilityLabel("\(size) Samples Buffer Size")
                        }
                    }
                    .padding(2)
                    .background(Color(NSColor.controlBackgroundColor).opacity(0.75))
                    .cornerRadius(6)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
                    )

                    if !AudioEngineManager.availableBufferSizes.contains(manager.selectedBufferSize) {
                        Text("Hardware buffer: \(manager.selectedBufferSize) samples")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                }
            }
            .frame(width: Self.sidebarWidth - 24)
            .padding(12)
        }
        // Keep scrolled content from drawing up under the window's title bar.
        .clipped()
        .frame(width: Self.sidebarWidth)
        .fixedSize(horizontal: true, vertical: false)
        .background(Color(NSColor.windowBackgroundColor))
        .layoutPriority(1)
    }

    private static func formatSampleRateKHz(_ sampleRateHz: Double) -> String {
        let khz = sampleRateHz / 1000.0
        if abs(khz.rounded() - khz) < 0.05 {
            return String(format: "%.0f", khz.rounded())
        }
        return String(format: "%.1f", khz)
    }

    private var engineButtonBackground: Color {
        if manager.isRunning { return Color.green.opacity(0.15) }
        if manager.isBusy || !manager.hasAnySupportedPlugin { return Color.secondary.opacity(0.15) }
        return Color.accentColor
    }

    private var engineButtonForeground: Color {
        if manager.isRunning { return .green }
        if manager.isBusy || !manager.hasAnySupportedPlugin { return .secondary }
        return .white
    }

    private var engineButtonBorder: Color {
        if manager.isRunning { return Color.green.opacity(0.4) }
        if manager.isBusy || !manager.hasAnySupportedPlugin { return Color.clear }
        return Color.accentColor
    }

    /// The hosted plugin's editor, or a placeholder while it loads or when it is unavailable.
    private var editor: some View {
        VStack(spacing: 0) {
            if !manager.hasAnySupportedPlugin {
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 48))
                        .foregroundColor(.orange)
                    Text("No Supported Line 6 Plugin Found")
                        .font(.title.weight(.bold))
                    Text("Pluck requires Line 6 Helix Native or Helix Stadium Native (Audio Unit) to function. Install either plugin and click Rescan Plugins.")
                        .font(.body)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 40)
                    Button("Rescan Plugins") {
                        manager.rescanPlugins()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let unit = manager.activeUnit {
                // Auto-fit sizes the window for the editor plus whatever sidebar is showing.
                AUViewRepresentable(
                    audioUnit: unit,
                    minimumEditorSize: editorMinSize,
                    sidebarWidth: isSidebarCollapsed ? 0 : Self.sidebarWidth + 1,
                    shouldSkipWindowResize: {
                        fullScreenController?.isFullScreenTransitionOrPending ?? false
                    }
                )
                    .id(ObjectIdentifier(unit))
            } else if case .error(let message) = manager.engineState {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 36))
                        .foregroundColor(.red)
                    Text("Audio Configuration Error")
                        .font(.headline)
                    Text(message)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 30)
                    HStack(spacing: 10) {
                        Button("Retry") {
                            manager.retryLoadingPlugin()
                        }
                        .buttonStyle(.borderedProminent)
                        ForEach(manager.availablePlugins.filter { $0 != manager.selectedPlugin }) { other in
                            Button("Open \(other.displayName)") {
                                manager.selectPlugin(other)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack {
                    ProgressView()
                        .scaleEffect(1.5)
                        .padding(.bottom, 10)
                    Text(manager.statusMessage)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // No minWidth or clipping here: the window's minimum width already keeps the editor at
        // least its plugin's minimum, and the editor host clips the plugin view itself. With
        // both modifiers, the title-bar part of the sidebar and divider stopped animating and
        // jumped into place after the sidebar slide.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(NSColor.underPageBackgroundColor))
    }
}

/// Puts the sidebar, engine, and output gain controls, the plugin switcher when both plugins
/// are installed, and the calm MIDI status pill in the window's title bar, without the Liquid
/// Glass capsule that macOS 26 and later draw behind toolbar items, so the buttons stay flat.
private struct TitleBarToolbar: ViewModifier {
    @Binding var isSidebarCollapsed: Bool
    @ObservedObject var manager: AudioEngineManager
    var midiPanelController: MIDIPanelController?

    func body(content: Content) -> some View {
        // Toolbar builders can't branch on availability before macOS 13, so branch here.
        if #available(macOS 26.0, *) {
            content.toolbar {
                ToolbarItemGroup(placement: .navigation) { buttons }
                    .sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .principal) { pluginSwitcher }
                    .sharedBackgroundVisibility(.hidden)
                ToolbarItemGroup(placement: .primaryAction) { trailingItems }
                    .sharedBackgroundVisibility(.hidden)
            }
        } else {
            content.toolbar {
                ToolbarItemGroup(placement: .navigation) { buttons }
                ToolbarItem(placement: .principal) { pluginSwitcher }
                ToolbarItemGroup(placement: .primaryAction) { trailingItems }
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        SidebarToggleButton(isCollapsed: $isSidebarCollapsed)
        EngineToggleButton(manager: manager)
        InputGainButton(
            gainModel: manager.inputGainModel,
            meterModel: manager.meterModel,
            isEngineRunning: manager.isRunning,
            hasAcousticFeedbackRisk: manager.hasAcousticFeedbackRisk
        )
        OutputVolumeButton(
            gainModel: manager.outputGainModel,
            meterModel: manager.meterModel,
            isEngineRunning: manager.isRunning
        )
    }

    // Toolbar builders can't branch before macOS 13, so the condition lives inside the item.
    @ViewBuilder private var pluginSwitcher: some View {
        if manager.canSwitchPlugins {
            PluginSwitcherButtons(manager: manager)
        }
    }

    @ViewBuilder private var trailingItems: some View {
        midiPill
        cpuMeter
    }

    @ViewBuilder private var cpuMeter: some View {
        CPUMeterButton(model: manager.cpuMeterModel)
    }

    @ViewBuilder private var midiPill: some View {
        if let midiPanelController {
            TitleBarMIDIPill(
                midiManager: manager.midiManager,
                panelController: midiPanelController,
                isEngineRunning: manager.isRunning
            )
        }
    }
}
