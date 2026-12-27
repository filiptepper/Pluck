import Foundation
import SwiftUI

/// Snapshot of real-time Audio DSP load metrics consumed by the UI meter timer.
public struct DSPLoadSnapshot: Equatable, Sendable {
    /// Whether at least one audio render cycle has been recorded since the last reset.
    public let hasSample: Bool
    /// Exponentially smoothed DSP load ratio where `1.0` equals 100% of the buffer budget.
    public let avgLoad: Float
    /// Highest single-cycle DSP load ratio observed since the previous consume call.
    public let windowPeakLoad: Float
    /// Number of render cycles that met or exceeded 100% budget since the previous consume call.
    public let newOverloads: UInt32
    /// Frame count of the most recently measured render cycle.
    public let lastFrameCount: UInt32

    public init(
        hasSample: Bool,
        avgLoad: Float,
        windowPeakLoad: Float,
        newOverloads: UInt32,
        lastFrameCount: UInt32
    ) {
        self.hasSample = hasSample
        self.avgLoad = avgLoad
        self.windowPeakLoad = windowPeakLoad
        self.newOverloads = newOverloads
        self.lastFrameCount = lastFrameCount
    }
}

/// Lock-free single-producer, single-consumer accumulator for real-time Audio DSP load metrics.
///
/// - Thread-safety invariant:
///   - `recordRenderCycle(...)` may only be called by the single audio render thread.
///   - `consumeSnapshot()` may be called by the UI meter timer.
///   - `reset()` must only be called while the audio engine is stopped.
final class DSPLoadMetrics: @unchecked Sendable {
    private static let smoothingTimeConstantSeconds: Double = 0.25

    private let avgLoadBits: UnsafeMutablePointer<PluckAtomicUInt32>
    private let windowPeakBits: UnsafeMutablePointer<PluckAtomicUInt32>
    private let overloadCount: UnsafeMutablePointer<PluckAtomicUInt32>
    private let lastFrameCount: UnsafeMutablePointer<PluckAtomicUInt32>
    private let hasSample: UnsafeMutablePointer<PluckAtomicUInt32>

    // Render-thread-only smoothing state (reset only while render is stopped).
    private var emaLoad: Float = 0.0
    private var emaInitialized: Bool = false

    init() {
        avgLoadBits = UnsafeMutablePointer<PluckAtomicUInt32>.allocate(capacity: 1)
        windowPeakBits = UnsafeMutablePointer<PluckAtomicUInt32>.allocate(capacity: 1)
        overloadCount = UnsafeMutablePointer<PluckAtomicUInt32>.allocate(capacity: 1)
        lastFrameCount = UnsafeMutablePointer<PluckAtomicUInt32>.allocate(capacity: 1)
        hasSample = UnsafeMutablePointer<PluckAtomicUInt32>.allocate(capacity: 1)

        pluck_atomic_u32_init(avgLoadBits, 0)
        pluck_atomic_u32_init(windowPeakBits, 0)
        pluck_atomic_u32_init(overloadCount, 0)
        pluck_atomic_u32_init(lastFrameCount, 0)
        pluck_atomic_u32_init(hasSample, 0)
    }

    deinit {
        avgLoadBits.deallocate()
        windowPeakBits.deallocate()
        overloadCount.deallocate()
        lastFrameCount.deallocate()
        hasSample.deallocate()
    }

    /// Resets all smoothing state and atomic accumulators.
    /// Must only be called while the audio engine is stopped.
    func reset() {
        emaLoad = 0.0
        emaInitialized = false
        pluck_atomic_u32_store_relaxed(avgLoadBits, 0)
        pluck_atomic_u32_store_relaxed(windowPeakBits, 0)
        pluck_atomic_u32_store_relaxed(overloadCount, 0)
        pluck_atomic_u32_store_relaxed(lastFrameCount, 0)
        pluck_atomic_u32_store_relaxed(hasSample, 0)
    }

    /// Records the duration of a single real-time render cycle (zero locks, zero allocations, zero ARC).
    func recordRenderCycle(elapsedNanoseconds: UInt64, frameCount: UInt32, sampleRate: Double) {
        guard frameCount > 0, sampleRate > 0 else { return }
        let dtSeconds = Double(frameCount) / sampleRate
        let budgetNs = dtSeconds * 1_000_000_000.0
        guard budgetNs > 0 else { return }

        let instantLoad = max(0.0, Float(Double(elapsedNanoseconds) / budgetNs))
        guard instantLoad.isFinite else { return }

        let alpha = Float(min(1.0, dtSeconds / (Self.smoothingTimeConstantSeconds + dtSeconds)))
        if !emaInitialized {
            emaLoad = instantLoad
            emaInitialized = true
        } else {
            emaLoad += alpha * (instantLoad - emaLoad)
        }

        pluck_atomic_u32_store_relaxed(avgLoadBits, emaLoad.bitPattern)

        let prevPeak = Float(bitPattern: pluck_atomic_u32_load_relaxed(windowPeakBits))
        if instantLoad > prevPeak {
            pluck_atomic_u32_store_relaxed(windowPeakBits, instantLoad.bitPattern)
        }

        if instantLoad >= CPUMeter.overloadThreshold {
            _ = pluck_atomic_u32_fetch_add_relaxed(overloadCount, 1)
        }

        pluck_atomic_u32_store_relaxed(lastFrameCount, frameCount)
        pluck_atomic_u32_store_relaxed(hasSample, 1)
    }

    /// Reads the latest smoothed load and atomically clears the window peak and overload counter.
    func consumeSnapshot() -> DSPLoadSnapshot {
        let sampled = pluck_atomic_u32_load_relaxed(hasSample) != 0
        let avg = Float(bitPattern: pluck_atomic_u32_load_relaxed(avgLoadBits))
        let peak = Float(bitPattern: pluck_atomic_u32_exchange_relaxed(windowPeakBits, 0))
        let overloads = pluck_atomic_u32_exchange_relaxed(overloadCount, 0)
        let frames = pluck_atomic_u32_load_relaxed(lastFrameCount)
        return DSPLoadSnapshot(
            hasSample: sampled,
            avgLoad: avg,
            windowPeakLoad: peak,
            newOverloads: overloads,
            lastFrameCount: frames
        )
    }
}

/// Pure formatting, threshold, and tooltip helpers for the Audio DSP load ("CPU") meter.
public enum CPUMeter: Sendable {
    public static let warningThreshold: Float = 0.70
    public static let criticalThreshold: Float = 0.90
    public static let overloadThreshold: Float = 1.00

    /// Visual severity bucket for the DSP load bar and text.
    public enum LoadSeverity: Equatable, Sendable {
        case idle
        case normal
        case warning
        case critical
    }

    /// Classifies the current DSP load and overload state into a display severity.
    public static func severity(forLoad load: Float, isRunning: Bool, hasOverloaded: Bool) -> LoadSeverity {
        guard isRunning else { return .idle }
        if hasOverloaded || (load.isFinite && load >= criticalThreshold) {
            return .critical
        }
        if load.isFinite && load >= warningThreshold {
            return .warning
        }
        return .normal
    }

    /// Normalizes a load ratio to a `[0.0, 1.0]` bar fill fraction.
    public static func barFill(forLoad load: Float, isRunning: Bool) -> Double {
        guard isRunning, load.isFinite else { return 0.0 }
        return max(0.0, min(1.0, Double(load)))
    }

    /// Formats a load ratio as a compact rounded percentage capped at `"999%"`.
    public static func formattedPercent(_ load: Float) -> String {
        guard load.isFinite, load > 0 else { return "0%" }
        let percent = min(999, Int((load * 100.0).rounded()))
        return "\(percent)%"
    }

    /// Computes the real-time render buffer budget in milliseconds.
    public static func bufferBudgetMs(bufferSize: UInt32, sampleRate: Double) -> Double? {
        guard bufferSize > 0, sampleRate > 0 else { return nil }
        return (Double(bufferSize) / sampleRate) * 1000.0
    }

    /// Formats a sample rate in Hz as a compact kHz label (e.g. `48` or `44.1`).
    public static func formatSampleRateKHz(_ sampleRateHz: Double) -> String {
        let khz = sampleRateHz / 1000.0
        if abs(khz.rounded() - khz) < 0.05 {
            return String(format: "%.0f", khz.rounded())
        }
        return String(format: "%.1f", khz)
    }

    /// Builds the fast hover tooltip text for the title-bar CPU meter.
    public static func tooltipText(
        isRunning: Bool,
        avgLoad: Float,
        peakLoad: Float,
        overloadCount: Int,
        bufferSize: UInt32,
        sampleRate: Double?
    ) -> String {
        guard isRunning else {
            return "Audio DSP Load · Engine stopped"
        }

        var parts: [String] = [
            "Audio DSP Load",
            "Avg \(formattedPercent(avgLoad))",
            "Peak \(formattedPercent(peakLoad))"
        ]

        if let rate = sampleRate, let budgetMs = bufferBudgetMs(bufferSize: bufferSize, sampleRate: rate) {
            parts.append(String(format: "Budget %.2f ms (%u @ %@ kHz)", budgetMs, bufferSize, formatSampleRateKHz(rate)))
        }

        if overloadCount > 0 {
            let word = overloadCount == 1 ? "overload" : "overloads"
            parts.append("\(overloadCount) \(word)")
            parts.append("Click to reset")
        } else if peakLoad > 0 {
            parts.append("Click to reset peak")
        }

        return parts.joined(separator: " · ")
    }

    /// Builds the concise Audio Diagnostics summary line for DSP load.
    public static func diagnosticsSummary(
        isRunning: Bool,
        avgLoad: Float,
        peakLoad: Float,
        overloadCount: Int
    ) -> String {
        guard isRunning else { return "Inactive" }
        let word = overloadCount == 1 ? "overload" : "overloads"
        return "avg \(formattedPercent(avgLoad)) (peak \(formattedPercent(peakLoad)), \(overloadCount) \(word))"
    }
}

/// Isolated observable model for the title-bar Audio DSP load meter so periodic updates
/// do not invalidate `ContentView` or `AUViewRepresentable`.
@MainActor
public final class CPUMeterModel: ObservableObject {
    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var barLoad: Float = 0.0
    @Published public private(set) var displayLoad: Float = 0.0
    @Published public private(set) var peakLoad: Float = 0.0
    @Published public private(set) var overloadCount: Int = 0
    @Published public private(set) var activeBufferSize: UInt32 = 0
    @Published public private(set) var activeSampleRate: Double? = nil

    private let textUpdateTickInterval: Int
    private var ticksSinceTextUpdate: Int = 0
    private var hasPublishedFirstSample: Bool = false

    /// Whether at least one DSP overload has occurred since session start or last reset.
    public var hasOverloaded: Bool {
        overloadCount > 0
    }

    /// Visual severity bucket for the meter bar and label.
    public var severity: CPUMeter.LoadSeverity {
        CPUMeter.severity(forLoad: barLoad, isRunning: isRunning, hasOverloaded: hasOverloaded)
    }

    /// Compact percentage string shown in the title bar (`"—"` when stopped).
    public var percentText: String {
        isRunning ? CPUMeter.formattedPercent(displayLoad) : "—"
    }

    /// Fast hover tooltip summarizing average, peak, buffer budget, and overload count.
    public var tooltipText: String {
        CPUMeter.tooltipText(
            isRunning: isRunning,
            avgLoad: displayLoad,
            peakLoad: peakLoad,
            overloadCount: overloadCount,
            bufferSize: activeBufferSize,
            sampleRate: activeSampleRate
        )
    }

    /// Diagnostic summary suitable for `Help → Copy Audio Diagnostics`.
    public var diagnosticsSummary: String {
        CPUMeter.diagnosticsSummary(
            isRunning: isRunning,
            avgLoad: displayLoad,
            peakLoad: peakLoad,
            overloadCount: overloadCount
        )
    }

    /// Creates a new meter model. Default `textUpdateTickInterval` of 8 updates text ~3.75 Hz from a 30 Hz timer.
    public init(textUpdateTickInterval: Int = 8) {
        self.textUpdateTickInterval = max(1, textUpdateTickInterval)
    }

    /// Begins a new running engine session with the active hardware buffer size and sample rate.
    public func startSession(bufferSize: UInt32, sampleRate: Double) {
        isRunning = true
        barLoad = 0.0
        displayLoad = 0.0
        peakLoad = 0.0
        overloadCount = 0
        activeBufferSize = bufferSize
        activeSampleRate = sampleRate > 0 ? sampleRate : nil
        ticksSinceTextUpdate = 0
        hasPublishedFirstSample = false
    }

    /// Applies a freshly consumed `DSPLoadSnapshot` from the 30 Hz meter timer.
    public func update(with snapshot: DSPLoadSnapshot) {
        guard isRunning, snapshot.hasSample else { return }

        if !hasPublishedFirstSample || abs(snapshot.avgLoad - barLoad) >= 0.005 {
            barLoad = snapshot.avgLoad
        }

        let observedPeak = max(snapshot.windowPeakLoad, snapshot.avgLoad)
        if observedPeak > peakLoad {
            peakLoad = observedPeak
        }

        if snapshot.newOverloads > 0 {
            overloadCount += Int(snapshot.newOverloads)
        }

        if !hasPublishedFirstSample || snapshot.newOverloads > 0 {
            displayLoad = snapshot.avgLoad
            ticksSinceTextUpdate = 0
        } else {
            ticksSinceTextUpdate += 1
            if ticksSinceTextUpdate >= textUpdateTickInterval {
                ticksSinceTextUpdate = 0
                if CPUMeter.formattedPercent(snapshot.avgLoad) != CPUMeter.formattedPercent(displayLoad) ||
                    abs(snapshot.avgLoad - displayLoad) >= 0.01 {
                    displayLoad = snapshot.avgLoad
                }
            }
        }

        hasPublishedFirstSample = true
    }

    /// Clears the latched peak load and overload count while keeping live load intact.
    public func clearPeakAndOverloads() {
        peakLoad = isRunning ? barLoad : 0.0
        overloadCount = 0
    }

    /// Resets the meter to its stopped/dimmed state.
    public func reset() {
        isRunning = false
        barLoad = 0.0
        displayLoad = 0.0
        peakLoad = 0.0
        overloadCount = 0
        activeBufferSize = 0
        activeSampleRate = nil
        ticksSinceTextUpdate = 0
        hasPublishedFirstSample = false
    }
}
