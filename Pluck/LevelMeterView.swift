import SwiftUI

/// Isolated observable model for 30 Hz VU meter updates so frequent meter refreshes
/// do not invalidate the entire `ContentView` hierarchy or `AUViewRepresentable`.
@MainActor
public final class AudioMeterModel: ObservableObject {
    @Published public private(set) var inputDB: Float = -60.0
    @Published public private(set) var outputDB: Float = -60.0
    @Published public private(set) var inputClipped: Bool = false
    @Published public private(set) var inputHardwareClipped: Bool = false
    @Published public private(set) var inputPeakHoldDB: Float = -60.0
    @Published public private(set) var outputClipped: Bool = false

    private static let peakHoldTicks: Int = 45 // ~1.5 s at 30 Hz
    private static let peakDecayDBPerTick: Float = 0.8
    private var inputPeakHoldTicksRemaining: Int = 0

    public init() {}

    /// Converts linear amplitude to dBFS clamped to [-60.0, 0.0].
    public static func linearToDB(_ amplitude: Float) -> Float {
        guard amplitude > 0.0 else { return -60.0 }
        let db = 20.0 * log10f(max(1e-5, amplitude))
        return max(-60.0, min(0.0, db))
    }

    public func update(
        inputRMS: Float,
        inputPeak: Float,
        rawInputPeak: Float? = nil,
        outputRMS: Float,
        outputPeak: Float
    ) {
        let newInDB = Self.linearToDB(inputRMS)
        let newInPeakDB = Self.linearToDB(inputPeak)
        let newOutDB = Self.linearToDB(outputRMS)
        let newInClip = inputPeak >= InputGain.hardwareClipThreshold
        let newInHWClip = (rawInputPeak ?? inputPeak) >= InputGain.hardwareClipThreshold
        let newOutClip = outputPeak >= 0.99

        if abs(newInDB - inputDB) >= 0.2 {
            inputDB = newInDB
        }
        if abs(newOutDB - outputDB) >= 0.2 {
            outputDB = newOutDB
        }

        if newInPeakDB >= inputPeakHoldDB {
            inputPeakHoldTicksRemaining = Self.peakHoldTicks
            if abs(newInPeakDB - inputPeakHoldDB) >= 0.2 {
                inputPeakHoldDB = newInPeakDB
            }
        } else if inputPeakHoldTicksRemaining > 0 {
            inputPeakHoldTicksRemaining -= 1
        } else {
            let decayed = max(-60.0, max(newInPeakDB, inputPeakHoldDB - Self.peakDecayDBPerTick))
            if abs(decayed - inputPeakHoldDB) >= 0.2 || (decayed == -60.0 && inputPeakHoldDB != -60.0) {
                inputPeakHoldDB = decayed
            }
        }

        if newInClip && !inputClipped {
            inputClipped = true
        }
        if newInHWClip && !inputHardwareClipped {
            inputHardwareClipped = true
        }
        if newOutClip && !outputClipped {
            outputClipped = true
        }
    }

    public func reset() {
        inputDB = -60.0
        outputDB = -60.0
        inputClipped = false
        inputHardwareClipped = false
        inputPeakHoldDB = -60.0
        inputPeakHoldTicksRemaining = 0
        outputClipped = false
    }

    public func clearInputClip() {
        inputClipped = false
        inputHardwareClipped = false
    }

    public func clearOutputClip() {
        outputClipped = false
    }
}

/// Compact studio dBFS audio level meter box with click-to-clear clip indicators,
/// clickable MUTE badges, and non-zero trim tags for Input and Output gain symmetry.
struct LevelMeterView: View {
    @ObservedObject var model: AudioMeterModel
    let inputGainModel: InputGainModel
    let outputGainModel: OutputGainModel

    fileprivate static let inputGradient = Gradient(stops: [
        .init(color: .green, location: 0.0),
        .init(color: Color(red: 0.52, green: 0.80, blue: 0.09), location: 0.72),
        .init(color: .yellow, location: 0.88),
        .init(color: .red, location: 1.0)
    ])

    fileprivate static let outputGradient = Gradient(stops: [
        .init(color: .blue, location: 0.0),
        .init(color: .cyan, location: 0.72),
        .init(color: .yellow, location: 0.88),
        .init(color: .red, location: 1.0)
    ])

    var body: some View {
        VStack(spacing: 6) {
            SidebarInputMeterRow(model: model, gainModel: inputGainModel)
            SidebarOutputMeterRow(model: model, gainModel: outputGainModel)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.75))
        .cornerRadius(6)
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
        )
    }
}

private struct SidebarInputMeterRow: View {
    @ObservedObject var model: AudioMeterModel
    @ObservedObject var gainModel: InputGainModel

    var body: some View {
        let trimBadge = gainModel.isMuted ? nil : InputGain.compactBadge(gainModel.gainDB)
        CompactLevelMeterRow(
            label: "IN",
            db: model.inputDB,
            clipped: model.inputClipped || model.inputHardwareClipped,
            isMuted: gainModel.isMuted,
            trimBadge: trimBadge,
            trimBoosted: InputGain.isBoosted(gainModel.gainDB),
            gradient: LevelMeterView.inputGradient,
            onClearClip: { model.clearInputClip() },
            onUnmute: { gainModel.setMuted(false) }
        )
    }
}

private struct SidebarOutputMeterRow: View {
    @ObservedObject var model: AudioMeterModel
    @ObservedObject var gainModel: OutputGainModel

    var body: some View {
        let trimBadge = gainModel.isMuted ? nil : OutputGain.compactBadge(gainModel.gainDB)
        CompactLevelMeterRow(
            label: "OUT",
            db: model.outputDB,
            clipped: model.outputClipped,
            isMuted: gainModel.isMuted,
            trimBadge: trimBadge,
            trimBoosted: OutputGain.isBoosted(gainModel.gainDB),
            gradient: LevelMeterView.outputGradient,
            onClearClip: { model.clearOutputClip() },
            onUnmute: { gainModel.setMuted(false) }
        )
    }
}

/// Single-line studio dBFS bar + numeric readout / click-to-clear CLIP or MUTE badge for the sidebar.
private struct CompactLevelMeterRow: View {
    let label: String
    let db: Float
    let clipped: Bool
    let isMuted: Bool
    let trimBadge: String?
    let trimBoosted: Bool
    let gradient: Gradient
    let onClearClip: () -> Void
    let onUnmute: () -> Void

    var body: some View {
        let normalized = CGFloat(max(0.0, min(1.0, (db + 60.0) / 60.0)))

        HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundColor(.secondary)
                .frame(width: 24, alignment: .leading)

            if let trimBadge {
                Text(trimBadge)
                    .font(.system(size: 9, weight: trimBoosted ? .semibold : .medium, design: .monospaced))
                    .foregroundColor(trimBoosted ? .orange : .secondary)
                    .lineLimit(1)
                    .fixedSize()
            }

            GeometryReader { geo in
                let barWidth = max(0, geo.size.width * normalized)
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.primary.opacity(0.12))

                    if clipped {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.red)
                            .frame(width: barWidth)
                    } else {
                        LinearGradient(gradient: gradient, startPoint: .leading, endPoint: .trailing)
                            .mask(
                                HStack(spacing: 0) {
                                    RoundedRectangle(cornerRadius: 2)
                                        .frame(width: barWidth)
                                    Spacer(minLength: 0)
                                }
                            )
                    }
                }
            }
            .frame(height: 7)
            .opacity(isMuted ? 0.45 : 1.0)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(label) Audio Level")
            .accessibilityValue(isMuted ? "Muted" : String(format: "%.1f dB", db))

            Group {
                if isMuted {
                    Button(action: onUnmute) {
                        Text("MUTE")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.red)
                            .foregroundColor(.white)
                            .cornerRadius(3)
                    }
                    .buttonStyle(PlainButtonStyle())
                    .help("Click to unmute \(label)")
                    .accessibilityLabel("Unmute \(label)")
                } else if clipped {
                    Button(action: onClearClip) {
                        Text("CLIP")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.red)
                            .foregroundColor(.white)
                            .cornerRadius(3)
                    }
                    .buttonStyle(PlainButtonStyle())
                    .help("Click to clear clip indicator")
                } else {
                    Text(String(format: "%.1f", db))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(width: 40, alignment: .trailing)
        }
    }
}

/// Isolated single-row Input meter with peak-hold marker, numeric peak readout, Helix
/// sweet-spot zone (`-18` to `-12 dBFS`), and pre-gain hardware vs post-gain clip warnings.
struct InputLevelMeterRow: View {
    @ObservedObject var model: AudioMeterModel
    let isEngineRunning: Bool
    let isMuted: Bool
    let isBoosted: Bool

    private var headerLabel: String {
        if !isEngineRunning { return "Input (Stopped)" }
        if isMuted { return "Input (Muted)" }
        return "Input"
    }

    private var peakHoldText: String {
        guard isEngineRunning && !isMuted && model.inputPeakHoldDB > -59.9 else {
            return "Peak —"
        }
        return String(format: "Peak %.1f dB", model.inputPeakHoldDB)
    }

    private func peakMarkerColor(_ peakDB: Float) -> Color {
        if peakDB >= -0.5 { return .red }
        if peakDB >= -6.0 { return .orange }
        return .primary
    }

    var body: some View {
        let rmsNormalized = CGFloat(max(0.0, min(1.0, (model.inputDB + 60.0) / 60.0)))
        let peakNormalized = CGFloat(max(0.0, min(1.0, (model.inputPeakHoldDB + 60.0) / 60.0)))
        let sweetMin = CGFloat((InputGain.sweetSpotMinDB + 60.0) / 60.0)
        let sweetMax = CGFloat((InputGain.sweetSpotMaxDB + 60.0) / 60.0)
        let anyClip = model.inputClipped || model.inputHardwareClipped

        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(headerLabel)
                        .font(.caption2)
                    if anyClip {
                        Button(action: { model.clearInputClip() }) {
                            Text("CLIP")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Color.red)
                                .foregroundColor(.white)
                                .cornerRadius(3)
                        }
                        .buttonStyle(PlainButtonStyle())
                        .help("Click to clear clip indicator")
                    }
                    Spacer()
                    Text(peakHoldText)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundColor(.secondary)
                    Text(String(format: "%.1f dB", model.inputDB))
                        .font(.system(.caption2, design: .monospaced))
                }

                GeometryReader { geo in
                    let w = geo.size.width
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.secondary.opacity(0.2))

                        // Subtle Helix input sweet-spot target zone (-18 to -12 dBFS).
                        Rectangle()
                            .fill(Color.green.opacity(0.18))
                            .frame(width: max(0, w * (sweetMax - sweetMin)), height: 6)
                            .offset(x: w * sweetMin)

                        RoundedRectangle(cornerRadius: 3)
                            .fill(anyClip ? Color.red : Color.green)
                            .frame(width: max(0, w * rmsNormalized), height: 6)

                        // Sweet-spot boundary ticks.
                        Rectangle()
                            .fill(Color.green.opacity(0.55))
                            .frame(width: 1, height: 8)
                            .offset(x: w * sweetMin)
                        Rectangle()
                            .fill(Color.green.opacity(0.55))
                            .frame(width: 1, height: 8)
                            .offset(x: w * sweetMax)

                        // Decaying peak-hold marker.
                        if model.inputPeakHoldDB > -59.9 {
                            RoundedRectangle(cornerRadius: 1)
                                .fill(peakMarkerColor(model.inputPeakHoldDB))
                                .frame(width: 2, height: 10)
                                .offset(x: min(max(0, w - 2), max(0, w * peakNormalized - 1)))
                        }
                    }
                    .frame(height: 10)
                }
                .frame(height: 10)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(headerLabel) Audio Level")
                .accessibilityValue("\(String(format: "%.1f dB", model.inputDB)), \(peakHoldText)")
            }
            .opacity((isEngineRunning && !isMuted) ? 1.0 : 0.55)

            if model.inputHardwareClipped {
                Button(action: { model.clearInputClip() }) {
                    Label("Interface clipping — lower hardware gain", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.red)
                }
                .buttonStyle(.plain)
                .help("Raw interface input reached 0 dBFS before Input Gain. Click to dismiss.")
            } else if isBoosted && model.inputClipped {
                Button(action: { model.clearInputClip() }) {
                    Label("Input clipping — lower gain", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.orange)
                }
                .buttonStyle(.plain)
                .help("Post-gain input reached 0 dBFS. Click to dismiss.")
            }
        }
    }
}

/// Isolated single-row Output meter observing `AudioMeterModel` directly so 30 Hz
/// refreshes inside popovers do not re-render parent views or controls.
struct OutputLevelMeterRow: View {
    @ObservedObject var model: AudioMeterModel
    let isEngineRunning: Bool
    var isBoosted: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LevelMeterRow(
                label: isEngineRunning ? "Output" : "Output (Stopped)",
                db: model.outputDB,
                clipped: model.outputClipped,
                tint: .blue,
                onClearClip: { model.clearOutputClip() }
            )
            .opacity(isEngineRunning ? 1.0 : 0.6)

            if isBoosted && model.outputClipped {
                Button(action: { model.clearOutputClip() }) {
                    Label("Output clipping — lower gain", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.orange)
                }
                .buttonStyle(.plain)
                .help("Post-gain output reached 0 dBFS. Click to dismiss.")
            }
        }
    }
}

/// dBFS bar + click-to-clear CLIP badge used in the output gain popover.
struct LevelMeterRow: View {
    let label: String
    let db: Float
    let clipped: Bool
    let tint: Color
    let onClearClip: () -> Void

    var body: some View {
        let normalized = CGFloat(max(0.0, min(1.0, (db + 60.0) / 60.0)))

        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(label)
                    .font(.caption2)
                Spacer()
                if clipped {
                    Button(action: onClearClip) {
                        Text("CLIP")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.red)
                            .foregroundColor(.white)
                            .cornerRadius(3)
                    }
                    .buttonStyle(PlainButtonStyle())
                    .help("Click to clear clip indicator")
                }
                Text(String(format: "%.1f dB", db))
                    .font(.system(.caption2, design: .monospaced))
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.secondary.opacity(0.2))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(clipped ? Color.red : tint)
                        .frame(width: max(0, geo.size.width * normalized))
                }
            }
            .frame(height: 6)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(label) Audio Level")
            .accessibilityValue(String(format: "%.1f dB", db))
        }
    }
}
