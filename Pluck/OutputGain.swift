import Foundation
import AVFoundation
import AudioToolbox
import Accelerate
import Darwin

/// Pure, zero-latency post-plugin output gain range, taper, stepping, linear conversion,
/// persistence, and formatting helpers.
/// Range: `-∞` (digital mute) through `-60.0…+12.0 dB`, with `0.0 dB` unity default.
public enum OutputGain: Sendable {
    public static let mutedDB: Float = -.infinity
    public static let minFiniteDB: Float = -60.0
    public static let maxDB: Float = 12.0
    public static let unityDB: Float = 0.0
    public static let stepDB: Float = 1.0

    /// Normalized slider position where `0.0 dB` sits (`70%` of track).
    public static let unitySliderPosition: Double = 0.70

    private static let muteTrackStop: Double = 0.01
    private static let midTrackStop: Double = 0.40
    private static let midDB: Float = -12.0

    public static func isMuted(_ db: Float) -> Bool {
        !db.isFinite || db < minFiniteDB
    }

    public static func isUnity(_ db: Float) -> Bool {
        db.isFinite && abs(db) < 0.05
    }

    public static func isBoosted(_ db: Float) -> Bool {
        db.isFinite && db >= 0.05
    }

    public static func clamp(_ db: Float) -> Float {
        if db.isNaN { return unityDB }
        if db == .infinity { return maxDB }
        if !db.isFinite || db < minFiniteDB { return mutedDB }
        let clamped = min(maxDB, db)
        return abs(clamped) < 0.05 ? unityDB : clamped
    }

    /// Converts gain in dB to linear amplitude (`0.0` at `-∞`, `1.0` at `0 dB`, `~3.981` at `+12 dB`).
    public static func linearGain(for db: Float) -> Float {
        let clamped = clamp(db)
        if isMuted(clamped) { return 0.0 }
        if isUnity(clamped) { return 1.0 }
        return powf(10.0, clamped / 20.0)
    }

    /// Maps a normalized `[0, 1]` slider value to dB with fine resolution in `-12…+12 dB`.
    public static func db(fromSliderPosition position: Double) -> Float {
        guard position.isFinite else { return unityDB }
        let p = max(0.0, min(1.0, position))
        if p < muteTrackStop {
            return mutedDB
        }
        let rawDB: Double
        if p <= midTrackStop {
            let t = (p - muteTrackStop) / (midTrackStop - muteTrackStop)
            rawDB = Double(minFiniteDB) + t * Double(midDB - minFiniteDB)
        } else {
            let t = (p - midTrackStop) / (1.0 - midTrackStop)
            rawDB = Double(midDB) + t * Double(maxDB - midDB)
        }
        if abs(rawDB) < 0.25 {
            return unityDB
        }
        let rounded = (rawDB * 10.0).rounded() / 10.0
        return clamp(Float(rounded))
    }

    /// Inverse mapping from dB to normalized `[0, 1]` slider position.
    public static func sliderPosition(for db: Float) -> Double {
        let clamped = clamp(db)
        if isMuted(clamped) {
            return 0.0
        }
        if clamped <= midDB {
            let t = Double(clamped - minFiniteDB) / Double(midDB - minFiniteDB)
            return muteTrackStop + t * (midTrackStop - muteTrackStop)
        }
        let t = Double(clamped - midDB) / Double(maxDB - midDB)
        return midTrackStop + t * (1.0 - midTrackStop)
    }

    /// Steps gain up by `stepDB` (`+1 dB`), moving from `-∞` to `minFiniteDB`.
    public static func stepUp(from db: Float) -> Float {
        let clamped = clamp(db)
        if isMuted(clamped) {
            return minFiniteDB
        }
        let next = ((clamped + stepDB) * 10.0).rounded() / 10.0
        return clamp(min(maxDB, next))
    }

    /// Steps gain down by `stepDB` (`-1 dB`), snapping to `-∞` below `minFiniteDB`.
    public static func stepDown(from db: Float) -> Float {
        let clamped = clamp(db)
        if isMuted(clamped) {
            return mutedDB
        }
        let next = ((clamped - stepDB) * 10.0).rounded() / 10.0
        if next < minFiniteDB - 0.001 {
            return mutedDB
        }
        return clamp(next)
    }

    /// Returns a finite `Double` suitable for `UserDefaults`, or `nil` when muted so Pluck
    /// never persists mute across relaunches.
    public static func encodeForStorage(_ db: Float) -> Double? {
        let clamped = clamp(db)
        if isMuted(clamped) { return nil }
        return Double(clamped)
    }

    /// Decodes a `UserDefaults` value back to a non-muted dB level; legacy/corrupt or muted
    /// sentinels fall back safely to `0.0 dB` (unity) so Pluck never starts silent.
    public static func decodeFromStorage(_ raw: Double) -> Float {
        if !raw.isFinite || raw < Double(minFiniteDB) {
            return unityDB
        }
        return clamp(Float(raw))
    }

    /// Full readout for popovers, tooltips, and diagnostics (e.g., `"+6.0 dB"`, `"0.0 dB"`, `"-∞ dB"`).
    public static func formattedDB(_ db: Float) -> String {
        let clamped = clamp(db)
        if isMuted(clamped) { return "-∞ dB" }
        if isUnity(clamped) { return "0.0 dB" }
        return clamped > 0
            ? String(format: "+%.1f dB", clamped)
            : String(format: "%.1f dB", clamped)
    }

    /// Compact title-bar badge text when gain is finite and non-zero (`nil` at unity or mute).
    public static func compactBadge(_ db: Float) -> String? {
        let clamped = clamp(db)
        if isMuted(clamped) || isUnity(clamped) { return nil }
        let isWhole = abs(clamped - clamped.rounded()) < 0.05
        if clamped > 0 {
            return isWhole ? String(format: "+%.0f dB", clamped) : String(format: "+%.1f dB", clamped)
        }
        return isWhole ? String(format: "%.0f dB", clamped) : String(format: "%.1f dB", clamped)
    }
}

/// Isolated observable model for Output Gain so high-frequency slider drags only re-render
/// the volume button, popover, and menu items rather than `ContentView` or `AUViewRepresentable`.
@MainActor
public final class OutputGainModel: ObservableObject {
    public static let storageKey = "pluck.outputGainDB"

    @Published public private(set) var gainDB: Float

    private let userDefaults: UserDefaults
    private var preMuteGainDB: Float
    var onGainChanged: ((Float) -> Void)?

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        let initialDB: Float
        if let saved = (userDefaults.object(forKey: Self.storageKey) as? NSNumber)?.doubleValue {
            initialDB = OutputGain.decodeFromStorage(saved)
        } else {
            initialDB = OutputGain.unityDB
        }
        self.gainDB = initialDB
        self.preMuteGainDB = initialDB
    }

    public var isMuted: Bool {
        OutputGain.isMuted(gainDB)
    }

    public var canIncrease: Bool {
        OutputGain.isMuted(gainDB) || gainDB < OutputGain.maxDB - 0.001
    }

    public var canDecrease: Bool {
        !OutputGain.isMuted(gainDB)
    }

    /// Updates the live output gain immediately; set `persist: false` during continuous slider
    /// drags and call `persistCurrentGain()` once the drag finishes.
    public func setGainDB(_ newDB: Float, persist: Bool = true) {
        let clamped = OutputGain.clamp(newDB)
        if !OutputGain.isMuted(clamped) {
            preMuteGainDB = clamped
        }
        if clamped != gainDB {
            gainDB = clamped
            onGainChanged?(clamped)
        }
        if persist {
            persistCurrentGain()
        }
    }

    /// Toggles click-free digital output mute (`-∞ dB`) while keeping the engine and Helix MIDI
    /// running. Unmuting restores the last non-muted gain level; mute is never persisted across relaunches.
    public func setMuted(_ muted: Bool) {
        guard muted != isMuted else { return }
        if muted {
            if !OutputGain.isMuted(gainDB) {
                preMuteGainDB = gainDB
            }
            setGainDB(OutputGain.mutedDB, persist: false)
        } else {
            let restored = OutputGain.isMuted(preMuteGainDB) ? OutputGain.unityDB : preMuteGainDB
            setGainDB(restored, persist: true)
        }
    }

    public func toggleMute() {
        setMuted(!isMuted)
    }

    /// Persists the current gain if non-muted. Muting leaves the last non-muted level intact so
    /// relaunching Pluck never starts unexpectedly silent.
    public func persistCurrentGain() {
        if let encoded = OutputGain.encodeForStorage(gainDB) {
            userDefaults.set(encoded, forKey: Self.storageKey)
        }
    }

    public func increase() {
        setGainDB(OutputGain.stepUp(from: gainDB), persist: true)
    }

    public func decrease() {
        setGainDB(OutputGain.stepDown(from: gainDB), persist: true)
    }

    public func reset() {
        setGainDB(OutputGain.unityDB, persist: true)
    }
}

// MARK: - Zero-Latency Per-Sample Ramped Gain Audio Unit

/// Lock-free DSP state shared between callers (`setTargetGain`) and the real-time audio thread.
private final class RampedGainDSPState: @unchecked Sendable {
    /// 5 ms exponential smoothing time constant (~15 ms to 95%, ~23 ms to 99%),
    /// eliminating zipper noise and mute/unmute clicks while feeling instantaneous.
    static let smoothingTimeConstantSeconds: Double = 0.005

    private let targetGainBits: UnsafeMutablePointer<PluckAtomicUInt32>
    private var dspLoadMetricsRef: Unmanaged<DSPLoadMetrics>?

    // Render-thread-only state (initialized in `allocateRenderResources` while render is stopped).
    var currentGain: Float = 1.0
    var smoothCoeff: Float = 0.004
    private var renderSampleRate: Double = 48000.0
    private var timebaseNumer: UInt64 = 1
    private var timebaseDenom: UInt64 = 1
    private var scratchBuffers: [UnsafeMutablePointer<Float>] = []
    private var scratchCapacityFrames: Int = 0

    init(initialLinearGain: Float = 1.0) {
        targetGainBits = UnsafeMutablePointer<PluckAtomicUInt32>.allocate(capacity: 1)
        pluck_atomic_u32_init(targetGainBits, initialLinearGain.bitPattern)
        currentGain = initialLinearGain
    }

    deinit {
        deallocateScratch()
        targetGainBits.deallocate()
    }

    func setTargetGain(_ linearGain: Float) {
        pluck_atomic_u32_store_relaxed(targetGainBits, linearGain.bitPattern)
    }

    func setDSPLoadMetrics(_ metrics: DSPLoadMetrics?) {
        dspLoadMetricsRef = metrics.map { Unmanaged.passUnretained($0) }
    }

    func loadTargetGain() -> Float {
        Float(bitPattern: pluck_atomic_u32_load_relaxed(targetGainBits))
    }

    func prepareForRender(sampleRate: Double, channelCount: Int, maxFrames: Int) {
        deallocateScratch()
        let safeRate = sampleRate > 0 ? sampleRate : 48000.0
        renderSampleRate = safeRate
        var timebase = mach_timebase_info_data_t()
        if mach_timebase_info(&timebase) == KERN_SUCCESS && timebase.numer > 0 && timebase.denom > 0 {
            timebaseNumer = UInt64(timebase.numer)
            timebaseDenom = UInt64(timebase.denom)
        } else {
            timebaseNumer = 1
            timebaseDenom = 1
        }
        smoothCoeff = Float(1.0 - exp(-1.0 / (Self.smoothingTimeConstantSeconds * safeRate)))
        currentGain = loadTargetGain()

        let safeFrames = max(1, maxFrames)
        let safeChannels = max(1, channelCount)
        scratchCapacityFrames = safeFrames
        scratchBuffers = (0..<safeChannels).map { _ in
            let ptr = UnsafeMutablePointer<Float>.allocate(capacity: safeFrames)
            ptr.initialize(repeating: 0.0, count: safeFrames)
            return ptr
        }
    }

    func deallocateScratch() {
        for ptr in scratchBuffers {
            ptr.deallocate()
        }
        scratchBuffers.removeAll()
        scratchCapacityFrames = 0
    }

    /// Real-time render function: zero locks, zero allocations, zero ObjC/ARC calls.
    func process(
        timestamp: UnsafePointer<AudioTimeStamp>,
        frameCount: AVAudioFrameCount,
        outputData: UnsafeMutablePointer<AudioBufferList>,
        pullInputBlock: AURenderPullInputBlock
    ) -> AUAudioUnitStatus {
        let count = Int(frameCount)
        guard count > 0 else { return noErr }

        let abl = UnsafeMutableAudioBufferListPointer(outputData)
        let byteSize = UInt32(count * MemoryLayout<Float>.size)

        // Fulfill AUv3 contract when host passes nil mData pointers.
        for idx in 0..<abl.count {
            if abl[idx].mData == nil {
                guard idx < scratchBuffers.count, count <= scratchCapacityFrames else {
                    return kAudioUnitErr_TooManyFramesToProcess
                }
                abl[idx].mData = UnsafeMutableRawPointer(scratchBuffers[idx])
                abl[idx].mDataByteSize = byteSize
            }
        }

        let startTicks = dspLoadMetricsRef != nil ? mach_absolute_time() : 0

        var pullFlags = AudioUnitRenderActionFlags(rawValue: 0)
        let pullStatus = pullInputBlock(&pullFlags, timestamp, frameCount, 0, outputData)
        guard pullStatus == noErr else { return pullStatus }

        let target = loadTargetGain()
        var current = currentGain
        let channelCount = abl.count

        if abs(target - current) < 1e-6 {
            currentGain = target
            if target == 0.0 {
                for ch in 0..<channelCount {
                    if let ptr = abl[ch].mData?.assumingMemoryBound(to: Float.self) {
                        vDSP_vclr(ptr, 1, vDSP_Length(count))
                    }
                }
            } else if abs(target - 1.0) >= 1e-6 {
                var gain = target
                for ch in 0..<channelCount {
                    if let ptr = abl[ch].mData?.assumingMemoryBound(to: Float.self) {
                        vDSP_vsmul(ptr, 1, &gain, ptr, 1, vDSP_Length(count))
                    }
                }
            }
        } else {
            let coeff = smoothCoeff
            if channelCount == 2,
               let left = abl[0].mData?.assumingMemoryBound(to: Float.self),
               let right = abl[1].mData?.assumingMemoryBound(to: Float.self) {
                for i in 0..<count {
                    current += (target - current) * coeff
                    left[i] *= current
                    right[i] *= current
                }
            } else {
                let startGain = current
                var endGain = startGain
                for ch in 0..<channelCount {
                    guard let ptr = abl[ch].mData?.assumingMemoryBound(to: Float.self) else { continue }
                    var g = startGain
                    for i in 0..<count {
                        g += (target - g) * coeff
                        ptr[i] *= g
                    }
                    endGain = g
                }
                current = endGain
            }

            if abs(target - current) < 1e-6 {
                current = target
            }
            currentGain = current
        }

        if let metricsRef = dspLoadMetricsRef {
            let endTicks = mach_absolute_time()
            let elapsedTicks = endTicks >= startTicks ? (endTicks - startTicks) : 0
            let elapsedNs: UInt64 = timebaseNumer == timebaseDenom
                ? elapsedTicks
                : UInt64((Double(elapsedTicks) * Double(timebaseNumer)) / Double(timebaseDenom))
            metricsRef.takeUnretainedValue().recordRenderCycle(
                elapsedNanoseconds: elapsedNs,
                frameCount: frameCount,
                sampleRate: renderSampleRate
            )
        }
        return noErr
    }
}

/// Zero-latency in-process Audio Unit applying per-sample exponentially smoothed linear gain
/// post-plugin (`0.0` for `-∞` mute up to `~3.981` for `+12 dB`), preventing clicks and zipper noise.
final class RampedGainAudioUnit: AUAudioUnit, @unchecked Sendable {
    static let componentDescription = AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: 0x5047414E,      // 'PGAN'
        componentManufacturer: 0x504C434B, // 'PLCK'
        componentFlags: 0,
        componentFlagsMask: 0
    )

    private static let registered: Void = {
        AUAudioUnit.registerSubclass(
            RampedGainAudioUnit.self,
            as: componentDescription,
            name: "Pluck Output Gain",
            version: 1
        )
    }()

    /// Synchronously instantiates an `AVAudioUnitEffect` backed by `RampedGainAudioUnit`.
    static func makeNode(
        initialGainDB: Float,
        dspLoadMetrics: DSPLoadMetrics? = nil
    ) -> (node: AVAudioUnitEffect, unit: RampedGainAudioUnit)? {
        _ = registered
        let node = AVAudioUnitEffect(audioComponentDescription: componentDescription)
        guard let unit = node.auAudioUnit as? RampedGainAudioUnit else { return nil }
        unit.setGainDB(initialGainDB)
        unit.setDSPLoadMetrics(dspLoadMetrics)
        return (node, unit)
    }

    private let dspState = RampedGainDSPState()
    private var retainedDSPLoadMetrics: DSPLoadMetrics?
    private var inputBus: AUAudioUnitBus
    private var outputBus: AUAudioUnitBus
    private var inputBusArrayStorage: AUAudioUnitBusArray!
    private var outputBusArrayStorage: AUAudioUnitBusArray!

    override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        guard let defaultFormat = AVAudioFormat(standardFormatWithSampleRate: 48000.0, channels: 2) else {
            throw NSError(domain: "RampedGainAudioUnit", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to create default stereo format."])
        }
        inputBus = try AUAudioUnitBus(format: defaultFormat)
        outputBus = try AUAudioUnitBus(format: defaultFormat)
        try super.init(componentDescription: componentDescription, options: options)
        inputBusArrayStorage = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [inputBus])
        outputBusArrayStorage = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [outputBus])
        maximumFramesToRender = 4096
    }

    deinit {
        dspState.setDSPLoadMetrics(nil)
        retainedDSPLoadMetrics = nil
    }

    override var inputBusses: AUAudioUnitBusArray { inputBusArrayStorage }
    override var outputBusses: AUAudioUnitBusArray { outputBusArrayStorage }
    override var canProcessInPlace: Bool { true }
    override var latency: TimeInterval { 0.0 }
    override var tailTime: TimeInterval { 0.0 }

    func setGainDB(_ gainDB: Float) {
        dspState.setTargetGain(OutputGain.linearGain(for: gainDB))
    }

    func setDSPLoadMetrics(_ metrics: DSPLoadMetrics?) {
        retainedDSPLoadMetrics = metrics
        dspState.setDSPLoadMetrics(metrics)
    }

    override func allocateRenderResources() throws {
        if outputBus.format.channelCount != inputBus.format.channelCount {
            setRenderResourcesAllocated(false)
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioUnitErr_FormatNotSupported))
        }
        try super.allocateRenderResources()
        dspState.prepareForRender(
            sampleRate: outputBus.format.sampleRate,
            channelCount: Int(outputBus.format.channelCount),
            maxFrames: Int(maximumFramesToRender)
        )
    }

    override func deallocateRenderResources() {
        dspState.deallocateScratch()
        super.deallocateRenderResources()
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        let state = dspState
        return { _, timestamp, frameCount, _, outputData, _, pullInputBlock in
            guard let pull = pullInputBlock else {
                return kAudioUnitErr_NoConnection
            }
            return state.process(
                timestamp: timestamp,
                frameCount: frameCount,
                outputData: outputData,
                pullInputBlock: pull
            )
        }
    }
}
