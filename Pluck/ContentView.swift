import SwiftUI
import AppKit

struct ContentView: View {
    @ObservedObject var manager: AudioEngineManager

    private var bufferSizeOptions: [UInt32] {
        var sizes = Set(AudioEngineManager.availableBufferSizes)
        sizes.insert(manager.selectedBufferSize)
        return sizes.sorted()
    }

    private var supportedPluginList: String {
        HostedPlugin.preferenceOrder.map { "\($0.vendor) \($0.displayName)" }.joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: 0) {
            // Sidebar (Left Controls): scrolls when it doesn't fit; PANIC stays pinned below it.
            VStack(spacing: 0) {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 18) {
                        // Mic Permission Warning
                        if manager.micPermissionDenied {
                            VStack(alignment: .leading, spacing: 6) {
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
                            .padding(8)
                            .background(Color.orange.opacity(0.15))
                            .cornerRadius(6)
                        }

                        // Acoustic Feedback Warning
                        if manager.hasAcousticFeedbackRisk {
                            HStack(alignment: .center, spacing: 8) {
                                Image(systemName: "speaker.wave.3.fill")
                                    .foregroundColor(.yellow)
                                    .font(.caption)
                                Text("Built-in Mic & Speakers selected — use headphones to avoid feedback.")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(8)
                            .background(Color.yellow.opacity(0.12))
                            .cornerRadius(6)
                        }

                        // Engine Switcher
                        Button(action: {
                            if manager.isRunning {
                                manager.stopEngine()
                            } else {
                                manager.startEngine()
                            }
                        }) {
                            HStack {
                                Image(systemName: manager.isRunning ? "stop.fill" : "play.fill")
                                Text(manager.isRunning ? "Stop Engine" : (manager.engineState == .starting ? "Starting..." : "Start Engine"))
                                    .font(.system(.body, design: .default).weight(.semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(manager.isRunning ? Color.red.opacity(0.85) : (manager.isBusy ? Color.gray.opacity(0.5) : Color.green.opacity(0.85)))
                            .foregroundColor(.white)
                            .cornerRadius(8)
                        }
                        .buttonStyle(PlainButtonStyle())
                        .disabled(manager.isBusy)
                        .keyboardShortcut(.space, modifiers: [.control])
                        .accessibilityLabel(manager.isRunning ? "Stop Audio Engine" : "Start Audio Engine")
                        .accessibilityHint("Press Ctrl+Space to toggle audio engine")

                        Text(manager.statusMessage)
                            .font(.caption2)
                            .foregroundColor(manager.engineState.isError ? .red : .secondary)
                            .italic()
                            .frame(maxWidth: .infinity, alignment: .center)
                            .multilineTextAlignment(.center)

                        Divider()

                        // Plugin Selection (lists installed plugins only)
                        VStack(alignment: .leading, spacing: 12) {
                            Text("PLUGIN")
                                .font(.caption.weight(.bold))
                                .foregroundColor(.secondary)

                            if manager.installedPlugins.isEmpty {
                                Text(manager.isHelixAvailable ? "Scanning..." : "No supported plugin installed")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            } else {
                                Picker("", selection: $manager.selectedPlugin) {
                                    if manager.selectedPlugin == nil {
                                        Text("Loading...").tag(nil as HostedPlugin?)
                                    }
                                    ForEach(manager.installedPlugins, id: \.self) { plugin in
                                        Text(plugin.displayName).tag(plugin as HostedPlugin?)
                                    }
                                }
                                .labelsHidden()
                                .disabled(manager.isBusy)
                                .accessibilityLabel("Plugin")
                                .help("Choose which installed plugin Pluck hosts. Each plugin keeps its own saved preset.")
                            }
                        }

                        Divider()

                        // Device Selection
                        VStack(alignment: .leading, spacing: 12) {
                            Text("AUDIO ROUTING")
                                .font(.caption.weight(.bold))
                                .foregroundColor(.secondary)

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Input Device")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                Picker("", selection: $manager.selectedInputDevice) {
                                    Text("None").tag(nil as AudioDevice?)
                                    ForEach(manager.availableDevices.filter { $0.inputChannels > 0 }, id: \.self) { dev in
                                        Text(dev.name).tag(dev as AudioDevice?)
                                    }
                                }
                                .labelsHidden()
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Input Channel")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                Picker("", selection: $manager.selectedInputChannel) {
                                    if let channels = manager.selectedInputDevice?.inputChannels, channels > 0 {
                                        ForEach(0..<channels, id: \.self) { ch in
                                            Text("Channel \(ch + 1)").tag(ch)
                                        }
                                    } else {
                                        Text("No channels").tag(0)
                                    }
                                }
                                .labelsHidden()
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Output Device")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                Picker("", selection: $manager.selectedOutputDevice) {
                                    Text("None").tag(nil as AudioDevice?)
                                    ForEach(manager.availableDevices.filter { $0.outputChannels > 0 }, id: \.self) { dev in
                                        Text(dev.name).tag(dev as AudioDevice?)
                                    }
                                }
                                .labelsHidden()
                            }
                        }

                        Divider()

                        // Settings (Buffer / Latency)
                        VStack(alignment: .leading, spacing: 10) {
                            Text("PERFORMANCE")
                                .font(.caption.weight(.bold))
                                .foregroundColor(.secondary)

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Buffer Size (Latency)")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                Picker("", selection: $manager.selectedBufferSize) {
                                    ForEach(bufferSizeOptions, id: \.self) { size in
                                        if AudioEngineManager.availableBufferSizes.contains(size) {
                                            Text("\(size) Samples").tag(size)
                                        } else {
                                            Text("\(size) Samples (Hardware)").tag(size)
                                        }
                                    }
                                }
                                .labelsHidden()
                            }

                            if let latencyMs = manager.estimatedRoundTripLatencyMs {
                                let sampleRateKhz = Int((manager.selectedOutputDevice?.sampleRate ?? 48000) / 1000)
                                Text(String(format: "Est. Round-Trip: %.1f ms (%d kHz)", latencyMs, sampleRateKhz))
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundColor(.secondary)
                            }

                            Toggle("Bypass Plugin", isOn: $manager.isBypassed)
                                .toggleStyle(CheckboxToggleStyle())
                                .font(.body)
                        }

                        Divider()

                        // Isolated 30 Hz VU Meters
                        LevelMeterView(model: manager.meterModel)
                    }
                    .frame(width: 250)
                    .padding(20)
                }
                // Keep scrolled content from drawing up under the window's title bar.
                .clipped()

                Divider()

                // Panic / Mute button, outside the scroll view so it is always reachable
                Button(action: {
                    manager.stopEngine()
                }) {
                    Text("PANIC (MUTE ALL)")
                        .font(.caption.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(Color.red)
                        .foregroundColor(.white)
                        .cornerRadius(6)
                }
                .buttonStyle(PlainButtonStyle())
                .keyboardShortcut(".", modifiers: [.command])
                .accessibilityLabel("Panic: Immediately Stop Engine and Mute All Audio")
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
            .frame(width: 290)
            .background(Color(NSColor.windowBackgroundColor))

            Rectangle()
                .fill(Color(NSColor.separatorColor))
                .frame(width: 1)
                .edgesIgnoringSafeArea(.all)

            // Main Window (Plugin Editor GUI)
            VStack(spacing: 0) {
                if !manager.isHelixAvailable {
                    VStack(spacing: 16) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 48))
                            .foregroundColor(.orange)
                        Text("No Supported Plugin Found")
                            .font(.title.weight(.bold))
                        Text("Pluck needs one of these Audio Unit plugins: \(supportedPluginList). Please install one and restart the app.")
                            .font(.body)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 40)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let unit = manager.helixUnit {
                    AUViewRepresentable(audioUnit: unit)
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
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(NSColor.underPageBackgroundColor))
        }
        .frame(minWidth: 1100, idealWidth: 1280, maxWidth: .infinity, minHeight: 680, idealHeight: 760, maxHeight: .infinity)
        .onAppear {
            manager.activate()
        }
    }
}
