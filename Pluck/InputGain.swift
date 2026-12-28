import Foundation
import AVFoundation
import AudioToolbox
import Accelerate

/// Shared dB classification, formatting, and smoothing helpers reused by Input and Output gain.
enum GainMath {
    /// 5 ms exponential smoothing time constant (~15 ms to 95%, ~23 ms to 99%),
    /// keeping gain drags and mute/unmute toggles zipper- and click-free.
    static let smoothingTimeConstantSeconds: Double = 0.005

    static func isUnity(_ db: Float) -> Bool {
        db.isFinite && abs(db) < 0.05
    }

    static func isBoosted(_ db: Float) -> Bool {
        db.isFinite && db >= 0.05
    }

    static func smoothingCoefficient(sampleRate: Double) -> Float {
        let safeRate = sampleRate > 0 ? sampleRate : 48000.0
        return Float(1.0 - exp(-1.0 / (smoothingTimeConstantSeconds * safeRate)))
    }

    static func formattedFiniteDB(_ clampedDB: Float) -> String {
        if isUnity(clampedDB) { return "0.0 dB" }
        return clampedDB > 0
            ? String(format: "+%.1f dB", clampedDB)
            : String(format: "%.1f dB", clampedDB)
    }

    static func compactFiniteBadge(_ clampedDB: Float) -> String? {
        if isUnity(clampedDB) { return nil }
        let isWhole = abs(clampedDB - clampedDB.rounded()) < 0.05
        if clampedDB > 0 {
            return isWhole ? String(format: "+%.0f dB", clampedDB) : String(format: "+%.1f dB", clampedDB)
        }
        return isWhole ? String(format: "%.0f dB", clampedDB) : String(format: "%.1f dB", clampedDB)
    }
}

/// Pure, zero-latency pre-plugin input gain range, symmetric linear taper, stepping, linear
/// conversion, persistence, calibration, and formatting helpers.
/// Range: `-24.0…+24.0 dB` with `0.0 dB` unity centered. Input Mute is independent of gain.
public enum InputGain: Sendable {
    public static let minDB: Float = -24.0
    public static let maxDB: Float = 24.0
    public static let unityDB: Float = 0.0
    public static let stepDB: Float = 1.0

    /// Normalized slider position where `0.0 dB` sits (exact center).
    public static let unitySliderPosition: Double = 0.50

    /// Target peak headroom and detection thresholds for 1-click strum calibration.
    public static let calibrationTargetPeakDB: Float = -12.0
    public static let calibrationMinSignalDB: Float = -48.0
    public static let hardwareClipThreshold: Float = 0.99

    /// Ideal Helix input peak zone shown on the popover meter (`-18` to `-12 dBFS`).
    public static let sweetSpotMinDB: Float = -18.0
    public static let sweetSpotMaxDB: Float = -12.0

    /// Result of evaluating a raw pre-gain peak amplitude during auto-calibration.
    public enum CalibrationOutcome: Equatable, Sendable {
        case success(recommendedDB: Float, measuredPeakDB: Float)
        case tooQuiet
        case hardwareClipped
    }

    public static func isUnity(_ db: Float) -> Bool {
        GainMath.isUnity(db)
    }

    public static func isBoosted(_ db: Float) -> Bool {
        GainMath.isBoosted(db)
    }

    public static func clamp(_ db: Float) -> Float {
        if db.isNaN { return unityDB }
        let clamped = min(maxDB, max(minDB, db))
        return abs(clamped) < 0.05 ? unityDB : clamped
    }

    /// Converts gain in dB (and independent mute state) to linear amplitude.
    public static func linearGain(for db: Float, isMuted: Bool = false) -> Float {
        if isMuted { return 0.0 }
        let clamped = clamp(db)
        if isUnity(clamped) { return 1.0 }
        return powf(10.0, clamped / 20.0)
    }

    /// Maps a normalized `[0, 1]` slider value linearly to `-24…+24 dB` with a small center detent.
    public static func db(fromSliderPosition position: Double) -> Float {
        guard position.isFinite else { return unityDB }
        let p = max(0.0, min(1.0, position))
        let rawDB = Double(minDB) + p * Double(maxDB - minDB)
        if abs(rawDB) < 0.35 {
            return unityDB
        }
        let rounded = (rawDB * 10.0).rounded() / 10.0
        return clamp(Float(rounded))
    }

    /// Inverse mapping from dB to normalized `[0, 1]` slider position (`0.0 dB` → `0.50`).
    public static func sliderPosition(for db: Float) -> Double {
        let clamped = clamp(db)
        return Double(clamped - minDB) / Double(maxDB - minDB)
    }

    /// Steps gain up by `stepDB` (`+1 dB`), clamped to `maxDB`.
    public static func stepUp(from db: Float) -> Float {
        let clamped = clamp(db)
        let next = ((clamped + stepDB) * 10.0).rounded() / 10.0
        return clamp(min(maxDB, next))
    }

    /// Steps gain down by `stepDB` (`-1 dB`), clamped to `minDB`.
    public static func stepDown(from db: Float) -> Float {
        let clamped = clamp(db)
        let next = ((clamped - stepDB) * 10.0).rounded() / 10.0
        return clamp(max(minDB, next))
    }

    public static func encodeForStorage(_ db: Float) -> Double {
        Double(clamp(db))
    }

    public static func decodeFromStorage(_ raw: Double) -> Float {
        guard raw.isFinite else { return unityDB }
        return clamp(Float(raw))
    }

    /// Evaluates the raw (pre-gain) peak amplitude captured during auto-calibration.
    public static func evaluateCalibration(rawPeakAmplitude: Float) -> CalibrationOutcome {
        guard rawPeakAmplitude.isFinite else { return .tooQuiet }
        if rawPeakAmplitude >= hardwareClipThreshold {
            return .hardwareClipped
        }
        let peakDB: Float = rawPeakAmplitude > 0.0
            ? 20.0 * log10f(max(1e-6, rawPeakAmplitude))
            : -120.0
        if peakDB < calibrationMinSignalDB {
            return .tooQuiet
        }
        let desired = ((calibrationTargetPeakDB - peakDB) * 10.0).rounded() / 10.0
        return .success(recommendedDB: clamp(desired), measuredPeakDB: peakDB)
    }

    /// Full readout for popovers, tooltips, and diagnostics (e.g., `"+6.0 dB"`, `"0.0 dB"`, `"-3.5 dB"`).
    public static func formattedDB(_ db: Float) -> String {
        GainMath.formattedFiniteDB(clamp(db))
    }

    /// Compact badge text when gain is non-zero (`nil` at unity).
    public static func compactBadge(_ db: Float) -> String? {
        GainMath.compactFiniteBadge(clamp(db))
    }
}

/// Persistent quick-recall input trim slot for swapping guitars (e.g., Strat, EMG, Bass).
public struct GuitarInputSlot: Codable, Equatable, Identifiable, Sendable {
    public let id: Int
    public var name: String
    public var gainDB: Float?

    public static let slotCount = 3

    public init(id: Int, name: String, gainDB: Float? = nil) {
        self.id = id
        self.name = name
        self.gainDB = gainDB.map { InputGain.clamp($0) }
    }

    public static var defaultSlots: [GuitarInputSlot] {
        (0..<slotCount).map { idx in
            GuitarInputSlot(id: idx, name: "Guitar \(idx + 1)", gainDB: nil)
        }
    }
}

/// Live UI state for 1-click strum calibration inside the Input Gain popover.
public enum InputCalibrationState: Equatable, Sendable {
    case idle
    case listening(secondsRemaining: Int)
    case succeeded(String)
    case failed(String)
}

/// Isolated observable model for Input Gain, independent click-free Input Mute, Guitar Slots,
/// and Auto-Calibration so high-frequency slider drags and countdown ticks only re-render the
/// input button, popover, sidebar IN row, and menu items rather than `ContentView` or the AU editor.
@MainActor
public final class InputGainModel: ObservableObject {
    public static let storageKey = "pluck.inputGainDB"
    public static let slotsStorageKey = "pluck.inputGainSlots"

    @Published public private(set) var gainDB: Float
    @Published public private(set) var isMuted: Bool = false
    @Published public private(set) var slots: [GuitarInputSlot]
    @Published public private(set) var calibrationState: InputCalibrationState = .idle

    private let userDefaults: UserDefaults
    private var calibrationTimer: Timer?
    private var calibrationSecondsRemaining: Int = 0
    private var calibrationPeakRaw: Float = 0.0
    var onEffectiveGainChanged: ((Float, Bool) -> Void)?

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        if let saved = (userDefaults.object(forKey: Self.storageKey) as? NSNumber)?.doubleValue {
            self.gainDB = InputGain.decodeFromStorage(saved)
        } else {
            self.gainDB = InputGain.unityDB
        }
        self.slots = Self.loadSlots(from: userDefaults)
    }

    public var canIncrease: Bool {
        gainDB < InputGain.maxDB - 0.001
    }

    public var canDecrease: Bool {
        gainDB > InputGain.minDB + 0.001
    }

    public var isCalibrating: Bool {
        if case .listening = calibrationState { return true }
        return false
    }

    /// Returns the first saved slot whose trim matches the current `gainDB`.
    public var activeSlotID: Int? {
        slots.first { slot in
            guard let saved = slot.gainDB else { return false }
            return abs(saved - gainDB) < 0.05
        }?.id
    }

    /// Updates input gain without modifying `isMuted` so you can dial trim while muted.
    public func setGainDB(_ newDB: Float, persist: Bool = true) {
        let clamped = InputGain.clamp(newDB)
        if clamped != gainDB {
            gainDB = clamped
            onEffectiveGainChanged?(clamped, isMuted)
        }
        if persist {
            persistCurrentGain()
        }
    }

    public func persistCurrentGain() {
        userDefaults.set(InputGain.encodeForStorage(gainDB), forKey: Self.storageKey)
    }

    /// Toggles click-free pre-Helix input mute without persisting mute or modifying `gainDB`.
    public func setMuted(_ muted: Bool) {
        guard muted != isMuted else { return }
        isMuted = muted
        onEffectiveGainChanged?(gainDB, muted)
    }

    public func toggleMute() {
        setMuted(!isMuted)
    }

    public func increase() {
        setGainDB(InputGain.stepUp(from: gainDB), persist: true)
    }

    public func decrease() {
        setGainDB(InputGain.stepDown(from: gainDB), persist: true)
    }

    public func reset() {
        setGainDB(InputGain.unityDB, persist: true)
    }

    // MARK: - Guitar Slots

    public func saveCurrentGain(toSlot id: Int) {
        guard let idx = slots.firstIndex(where: { $0.id == id }) else { return }
        slots[idx].gainDB = InputGain.clamp(gainDB)
        persistSlots()
    }

    public func applySlot(_ id: Int) {
        guard let slot = slots.first(where: { $0.id == id }), let saved = slot.gainDB else { return }
        setGainDB(saved, persist: true)
    }

    public func renameSlot(_ id: Int, to rawName: String) {
        guard let idx = slots.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            slots[idx].name = "Guitar \(id + 1)"
        } else {
            slots[idx].name = String(trimmed.prefix(16))
        }
        persistSlots()
    }

    public func clearSlot(_ id: Int) {
        guard let idx = slots.firstIndex(where: { $0.id == id }) else { return }
        slots[idx].gainDB = nil
        persistSlots()
    }

    private func persistSlots() {
        if let data = try? JSONEncoder().encode(slots) {
            userDefaults.set(data, forKey: Self.slotsStorageKey)
        }
    }

    private static func loadSlots(from defaults: UserDefaults) -> [GuitarInputSlot] {
        guard let data = defaults.data(forKey: slotsStorageKey),
              let decoded = try? JSONDecoder().decode([GuitarInputSlot].self, from: data) else {
            return GuitarInputSlot.defaultSlots
        }
        return (0..<GuitarInputSlot.slotCount).map { id in
            if let existing = decoded.first(where: { $0.id == id }) {
                let sanitizedName = existing.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let name = sanitizedName.isEmpty ? "Guitar \(id + 1)" : String(sanitizedName.prefix(16))
                let gain = existing.gainDB.flatMap { $0.isFinite ? InputGain.clamp($0) : nil }
                return GuitarInputSlot(id: id, name: name, gainDB: gain)
            }
            return GuitarInputSlot(id: id, name: "Guitar \(id + 1)", gainDB: nil)
        }
    }

    // MARK: - Auto-Calibration

    /// Starts measuring raw (pre-gain) peak amplitude for `durationSeconds` so calibration
    /// works even while Input is muted.
    public func beginCalibration(durationSeconds: Int = 3) {
        stopCalibrationTimer()
        let seconds = max(1, durationSeconds)
        calibrationPeakRaw = 0.0
        calibrationSecondsRemaining = seconds
        calibrationState = .listening(secondsRemaining: seconds)

        let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] t in
            guard self != nil else {
                t.invalidate()
                return
            }
            Task { @MainActor [weak self] in
                self?.handleCalibrationTick()
            }
        }
        calibrationTimer = timer
    }

    /// Feeds raw pre-gain peak amplitude samples captured while calibration is listening.
    public func recordCalibrationSample(rawPeak: Float) {
        guard isCalibrating, rawPeak.isFinite else { return }
        if rawPeak > calibrationPeakRaw {
            calibrationPeakRaw = rawPeak
        }
    }

    /// Finishes calibration immediately using the highest raw peak recorded so far.
    public func finishCalibration() {
        stopCalibrationTimer()
        switch InputGain.evaluateCalibration(rawPeakAmplitude: calibrationPeakRaw) {
        case .success(let recommendedDB, let measuredPeakDB):
            setGainDB(recommendedDB, persist: true)
            let peakStr = String(format: "%.1f", measuredPeakDB)
            calibrationState = .succeeded("Set to \(InputGain.formattedDB(recommendedDB)) (raw peak \(peakStr) dB)")
        case .tooQuiet:
            calibrationState = .failed("No signal detected — strum harder and retry")
        case .hardwareClipped:
            calibrationState = .failed("Interface clipped — lower hardware gain and retry")
        }
    }

    public func cancelCalibration() {
        guard isCalibrating || calibrationTimer != nil else { return }
        stopCalibrationTimer()
        calibrationState = .idle
    }

    public func dismissCalibrationNotice() {
        if !isCalibrating {
            calibrationState = .idle
        }
    }

    private func handleCalibrationTick() {
        guard isCalibrating else {
            stopCalibrationTimer()
            return
        }
        calibrationSecondsRemaining -= 1
        if calibrationSecondsRemaining <= 0 {
            finishCalibration()
        } else {
            calibrationState = .listening(secondsRemaining: calibrationSecondsRemaining)
        }
    }

    private func stopCalibrationTimer() {
        calibrationTimer?.invalidate()
        calibrationTimer = nil
    }
}

// MARK: - Zero-Latency Per-Sample Ramped Pre-Plugin Input Gain Audio Unit

/// Lock-free DSP state shared between callers (`setTargetGain`) and the real-time audio thread.
///
/// - Lifetime invariant: `setRingBuffer(_:)` stores an `Unmanaged` reference while the owning
///   `InputGainAudioUnit` retains the `AudioRingBuffer` strongly, ensuring zero ARC traffic on
///   the real-time render thread.
private final class InputGainDSPState: @unchecked Sendable {
    private let targetGainBits: UnsafeMutablePointer<PluckAtomicUInt32>
    private var ringBufferRef: Unmanaged<AudioRingBuffer>?

    // Render-thread-only state (initialized in `allocateRenderResources` while render is stopped).
    var currentGain: Float = 1.0
    var smoothCoeff: Float = 0.004
    private var scratchBuffer: UnsafeMutablePointer<Float>?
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

    func setRingBuffer(_ ringBuffer: AudioRingBuffer?) {
        ringBufferRef = ringBuffer.map { Unmanaged.passUnretained($0) }
    }

    func loadTargetGain() -> Float {
        Float(bitPattern: pluck_atomic_u32_load_relaxed(targetGainBits))
    }

    func prepareForRender(sampleRate: Double, maxFrames: Int) {
        deallocateScratch()
        smoothCoeff = GainMath.smoothingCoefficient(sampleRate: sampleRate)
        currentGain = loadTargetGain()

        let safeFrames = max(1, maxFrames)
        let ptr = UnsafeMutablePointer<Float>.allocate(capacity: safeFrames)
        ptr.initialize(repeating: 0.0, count: safeFrames)
        scratchBuffer = ptr
        scratchCapacityFrames = safeFrames
    }

    func deallocateScratch() {
        if let ptr = scratchBuffer {
            ptr.deallocate()
            scratchBuffer = nil
        }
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
        guard !abl.isEmpty else { return noErr }
        let byteSize = UInt32(count * MemoryLayout<Float>.size)

        if abl[0].mData == nil {
            guard let scratch = scratchBuffer, count <= scratchCapacityFrames else {
                return kAudioUnitErr_TooManyFramesToProcess
            }
            abl[0].mData = UnsafeMutableRawPointer(scratch)
            abl[0].mDataByteSize = byteSize
        }

        var pullFlags = AudioUnitRenderActionFlags(rawValue: 0)
        let pullStatus = pullInputBlock(&pullFlags, timestamp, frameCount, 0, outputData)
        guard pullStatus == noErr else { return pullStatus }

        guard let ptr = abl[0].mData?.assumingMemoryBound(to: Float.self) else {
            return noErr
        }

        // Measure pre-gain raw peak for hardware ADC clip warnings and silent auto-calibration.
        var rawPeak: Float = 0.0
        vDSP_maxmgv(ptr, 1, &rawPeak, vDSP_Length(count))

        let target = loadTargetGain()
        var current = currentGain

        if abs(target - current) < 1e-6 {
            currentGain = target
            if target == 0.0 {
                vDSP_vclr(ptr, 1, vDSP_Length(count))
            } else if abs(target - 1.0) >= 1e-6 {
                var gain = target
                vDSP_vsmul(ptr, 1, &gain, ptr, 1, vDSP_Length(count))
            }
        } else {
            let coeff = smoothCoeff
            for i in 0..<count {
                current += (target - current) * coeff
                ptr[i] *= current
            }
            if abs(target - current) < 1e-6 {
                current = target
            }
            currentGain = current
        }

        // Measure post-gain RMS/peak entering Helix.
        if let rbRef = ringBufferRef {
            var postRMS: Float = 0.0
            var postPeak: Float = 0.0
            vDSP_rmsqv(ptr, 1, &postRMS, vDSP_Length(count))
            vDSP_maxmgv(ptr, 1, &postPeak, vDSP_Length(count))
            rbRef.takeUnretainedValue().recordInputMetrics(rms: postRMS, peak: postPeak, rawPeak: rawPeak)
        }

        return noErr
    }
}

/// Zero-latency in-process mono Audio Unit applying per-sample smoothed pre-plugin input gain
/// and independent click-free mute, while publishing both post-gain input meters and pre-gain
/// raw peak levels to `AudioRingBuffer`.
final class InputGainAudioUnit: AUAudioUnit, @unchecked Sendable {
    static let componentDescription = AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: 0x5049474E,      // 'PIGN'
        componentManufacturer: 0x504C434B, // 'PLCK'
        componentFlags: 0,
        componentFlagsMask: 0
    )

    private static let registered: Void = {
        AUAudioUnit.registerSubclass(
            InputGainAudioUnit.self,
            as: componentDescription,
            name: "Pluck Input Gain",
            version: 1
        )
    }()

    /// Synchronously instantiates an `AVAudioUnitEffect` backed by `InputGainAudioUnit`.
    static func makeNode(
        initialGainDB: Float,
        isMuted: Bool,
        ringBuffer: AudioRingBuffer?
    ) -> (node: AVAudioUnitEffect, unit: InputGainAudioUnit)? {
        _ = registered
        let node = AVAudioUnitEffect(audioComponentDescription: componentDescription)
        guard let unit = node.auAudioUnit as? InputGainAudioUnit else { return nil }
        unit.setGain(db: initialGainDB, isMuted: isMuted)
        unit.setRingBuffer(ringBuffer)
        return (node, unit)
    }

    private let dspState = InputGainDSPState()
    private var retainedRingBuffer: AudioRingBuffer?
    private var inputBus: AUAudioUnitBus
    private var outputBus: AUAudioUnitBus
    private var inputBusArrayStorage: AUAudioUnitBusArray!
    private var outputBusArrayStorage: AUAudioUnitBusArray!

    override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        guard let defaultFormat = AVAudioFormat(standardFormatWithSampleRate: 48000.0, channels: 1) else {
            throw NSError(domain: "InputGainAudioUnit", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed to create default mono format."])
        }
        inputBus = try AUAudioUnitBus(format: defaultFormat)
        outputBus = try AUAudioUnitBus(format: defaultFormat)
        try super.init(componentDescription: componentDescription, options: options)
        inputBusArrayStorage = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [inputBus])
        outputBusArrayStorage = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [outputBus])
        maximumFramesToRender = 4096
    }

    deinit {
        dspState.setRingBuffer(nil)
        retainedRingBuffer = nil
    }

    override var inputBusses: AUAudioUnitBusArray { inputBusArrayStorage }
    override var outputBusses: AUAudioUnitBusArray { outputBusArrayStorage }
    override var channelCapabilities: [NSNumber]? { [1, 1] }
    override var canProcessInPlace: Bool { true }
    override var latency: TimeInterval { 0.0 }
    override var tailTime: TimeInterval { 0.0 }

    func setGain(db: Float, isMuted: Bool) {
        dspState.setTargetGain(InputGain.linearGain(for: db, isMuted: isMuted))
    }

    func setRingBuffer(_ ringBuffer: AudioRingBuffer?) {
        retainedRingBuffer = ringBuffer
        dspState.setRingBuffer(ringBuffer)
    }

    override func allocateRenderResources() throws {
        if outputBus.format.channelCount != 1 || inputBus.format.channelCount != 1 {
            setRenderResourcesAllocated(false)
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioUnitErr_FormatNotSupported))
        }
        try super.allocateRenderResources()
        dspState.prepareForRender(
            sampleRate: outputBus.format.sampleRate,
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
