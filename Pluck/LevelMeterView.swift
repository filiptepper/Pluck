import SwiftUI

/// Isolated observable model for 30 Hz VU meter updates so frequent meter refreshes
/// do not invalidate the entire `ContentView` hierarchy or `AUViewRepresentable`.
@MainActor
public final class AudioMeterModel: ObservableObject {
    @Published public private(set) var inputDB: Float = -60.0
    @Published public private(set) var outputDB: Float = -60.0
    @Published public private(set) var inputClipped: Bool = false
    @Published public private(set) var outputClipped: Bool = false

    public init() {}

    /// Converts linear amplitude to dBFS clamped to [-60.0, 0.0].
    public static func linearToDB(_ amplitude: Float) -> Float {
        guard amplitude > 0.0 else { return -60.0 }
        let db = 20.0 * log10f(max(1e-5, amplitude))
        return max(-60.0, min(0.0, db))
    }

    public func update(inputRMS: Float, inputPeak: Float, outputRMS: Float, outputPeak: Float) {
        let newInDB = Self.linearToDB(inputRMS)
        let newOutDB = Self.linearToDB(outputRMS)
        let newInClip = inputPeak >= 0.99
        let newOutClip = outputPeak >= 0.99

        if abs(newInDB - inputDB) >= 0.2 {
            inputDB = newInDB
        }
        if abs(newOutDB - outputDB) >= 0.2 {
            outputDB = newOutDB
        }
        if newInClip && !inputClipped {
            inputClipped = true
        }
        if newOutClip && !outputClipped {
            outputClipped = true
        }
    }

    public func reset() {
        inputDB = -60.0
        outputDB = -60.0
        inputClipped = false
        outputClipped = false
    }

    public func clearInputClip() {
        inputClipped = false
    }

    public func clearOutputClip() {
        outputClipped = false
    }
}

/// Logarithmic dBFS audio level meter with a click-to-clear clip indicator.
struct LevelMeterView: View {
    @ObservedObject var model: AudioMeterModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("AUDIO LEVELS")
                .font(.caption.weight(.bold))
                .foregroundColor(.secondary)

            LevelMeterRow(
                label: "Input",
                db: model.inputDB,
                clipped: model.inputClipped,
                tint: .green,
                onClearClip: { model.clearInputClip() }
            )

            LevelMeterRow(
                label: "Output",
                db: model.outputDB,
                clipped: model.outputClipped,
                tint: .blue,
                onClearClip: { model.clearOutputClip() }
            )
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
                Label("Output clipping — lower gain", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.orange)
            }
        }
    }
}

/// Shared dBFS bar + click-to-clear CLIP badge used in both the sidebar and output popover.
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
