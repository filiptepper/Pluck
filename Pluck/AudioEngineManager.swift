import Foundation
import AVFoundation
import CoreAudio
import AudioToolbox
import Accelerate
import os

/// An Audio Unit plugin that Pluck can host.
///
/// To support another plugin, add a case with the type, subtype and manufacturer codes that
/// `auval -a` prints for it, give it a display name and preset file name, and add it to `preferenceOrder`.
/// The sidebar's PLUGIN picker lists only the cases that are installed.
public enum HostedPlugin: String, CaseIterable, Sendable {
    /// Line 6 Helix Stadium Native (`aumf/6C63/LSIX`).
    case helixStadiumNative
    /// Line 6 Helix Native (`aumf/6HPA/LSIX`).
    case helixNative

    /// Plugins in the order Pluck tries them when no choice is saved: Helix Stadium Native first, then Helix Native.
    public static let preferenceOrder: [HostedPlugin] = [.helixStadiumNative, .helixNative]

    /// Human-readable product name shown in the UI and diagnostics.
    public var displayName: String {
        switch self {
        case .helixStadiumNative: return "Helix Stadium Native"
        case .helixNative: return "Helix Native"
        }
    }

    /// The plugin's maker, shown alongside the product name where space allows.
    public var vendor: String {
        switch self {
        case .helixStadiumNative, .helixNative: return "Line 6"
        }
    }

    /// The Audio Unit's four-character component type code.
    public var componentType: OSType {
        switch self {
        case .helixStadiumNative, .helixNative: return kAudioUnitType_MusicEffect // 'aumf'
        }
    }

    /// The Audio Unit's four-character subtype code.
    public var subType: OSType {
        switch self {
        case .helixStadiumNative: return 0x36433633 // '6C63'
        case .helixNative: return 0x36485041        // '6HPA'
        }
    }

    /// The Audio Unit's four-character manufacturer code.
    public var manufacturer: OSType {
        switch self {
        case .helixStadiumNative, .helixNative: return 0x4c534958 // 'LSIX' (Line 6)
        }
    }

    /// The component description used to find and instantiate the Audio Unit.
    public var componentDescription: AudioComponentDescription {
        AudioComponentDescription(
            componentType: componentType,
            componentSubType: subType,
            componentManufacturer: manufacturer,
            componentFlags: 0,
            componentFlagsMask: 0
        )
    }

    /// File name of this plugin's saved preset. Helix Native keeps the original name so existing tones carry over.
    public var presetFileName: String {
        switch self {
        case .helixStadiumNative: return "preset-stadium.plist"
        case .helixNative: return "preset.plist"
        }
    }
}

/// Strongly typed lifecycle state for `AudioEngineManager`.
public enum EngineState: Equatable, Sendable {
    case idle
    case loadingPlugin
    case ready
    case starting
    case running
    case error(String)

    public var statusText: String {
        switch self {
        case .idle:
            return "Ready. Select devices and Start Engine."
        case .loadingPlugin:
            return "Loading plugin..."
        case .ready:
            return "Plugin loaded."
        case .starting:
            return "Starting Audio Engine..."
        case .running:
            return "Engine active."
        case .error(let message):
            return message
        }
    }

    public var isError: Bool {
        if case .error = self { return true }
        return false
    }
}

/// Abstraction over CoreAudio HAL operations for hermetic unit testing.
public protocol AudioHardwareProviding: Sendable {
    func destroyAllOrphanedAggregateDevices()
    func getAllDevices() -> [AudioDevice]
    func getDefaultDeviceID(isInput: Bool) -> AudioDeviceID?
    func getBufferSize(deviceID: AudioDeviceID) -> UInt32
    func setBufferSize(deviceID: AudioDeviceID, size: UInt32) -> Bool
    func getNominalSampleRate(deviceID: AudioDeviceID) -> Double
    func setNominalSampleRate(deviceID: AudioDeviceID, sampleRate: Double) -> Bool
    func getChannelCount(deviceID: AudioDeviceID, isInput: Bool) -> Int
    func getSubDeviceUIDs(for multiOutputDeviceID: AudioDeviceID) -> [String]
    func getDeviceID(for uid: String) -> AudioDeviceID?
    func createMultiOutputAggregate(for multiOutputDeviceID: AudioDeviceID) -> AudioDeviceID?
    @discardableResult func destroyAggregateDevice(_ deviceID: AudioDeviceID) -> Bool
    func getDeviceLatencyFrames(deviceID: AudioDeviceID, isInput: Bool) -> UInt32
    func addDevicesListener(queue: DispatchQueue, block: @escaping @Sendable () -> Void) -> DeviceListenerToken?
}

/// Live CoreAudio HAL implementation backed by `CoreAudioHelper`.
public struct SystemAudioHardware: AudioHardwareProviding {
    public init() {}

    public func destroyAllOrphanedAggregateDevices() {
        CoreAudioHelper.destroyAllOrphanedAggregateDevices()
    }

    public func getAllDevices() -> [AudioDevice] {
        CoreAudioHelper.getAllDevices()
    }

    public func getDefaultDeviceID(isInput: Bool) -> AudioDeviceID? {
        CoreAudioHelper.getDefaultDeviceID(isInput: isInput)
    }

    public func getBufferSize(deviceID: AudioDeviceID) -> UInt32 {
        CoreAudioHelper.getBufferSize(deviceID: deviceID)
    }

    public func setBufferSize(deviceID: AudioDeviceID, size: UInt32) -> Bool {
        CoreAudioHelper.setBufferSize(deviceID: deviceID, size: size)
    }

    public func getNominalSampleRate(deviceID: AudioDeviceID) -> Double {
        CoreAudioHelper.getNominalSampleRate(deviceID: deviceID)
    }

    public func setNominalSampleRate(deviceID: AudioDeviceID, sampleRate: Double) -> Bool {
        CoreAudioHelper.setNominalSampleRate(deviceID: deviceID, sampleRate: sampleRate)
    }

    public func getChannelCount(deviceID: AudioDeviceID, isInput: Bool) -> Int {
        CoreAudioHelper.getChannelCount(deviceID: deviceID, isInput: isInput)
    }

    public func getSubDeviceUIDs(for multiOutputDeviceID: AudioDeviceID) -> [String] {
        CoreAudioHelper.getSubDeviceUIDs(for: multiOutputDeviceID)
    }

    public func getDeviceID(for uid: String) -> AudioDeviceID? {
        CoreAudioHelper.getDeviceID(for: uid)
    }

    public func createMultiOutputAggregate(for multiOutputDeviceID: AudioDeviceID) -> AudioDeviceID? {
        CoreAudioHelper.createMultiOutputAggregate(for: multiOutputDeviceID)
    }

    @discardableResult
    public func destroyAggregateDevice(_ deviceID: AudioDeviceID) -> Bool {
        CoreAudioHelper.destroyAggregateDevice(deviceID)
    }

    public func getDeviceLatencyFrames(deviceID: AudioDeviceID, isInput: Bool) -> UInt32 {
        CoreAudioHelper.getDeviceLatencyFrames(deviceID: deviceID, isInput: isInput)
    }

    public func addDevicesListener(queue: DispatchQueue, block: @escaping @Sendable () -> Void) -> DeviceListenerToken? {
        CoreAudioHelper.addDevicesListener(queue: queue, block: block)
    }
}

/// Abstraction over `AVAudioEngine` + `AudioInputCapturer` graph lifecycle for deterministic testing.
protocol AudioBackendControlling: AnyObject, Sendable {
    var activeEngineID: ObjectIdentifier? { get }
    func isComponentAvailable(_ desc: AudioComponentDescription) -> Bool
    func instantiateAudioUnit(_ desc: AudioComponentDescription, completion: @escaping @Sendable (AVAudioUnit?, Error?) -> Void)
    func preparePassively(audioUnit: AVAudioUnit, ringBuffer: AudioRingBuffer)
    func configureAndStart(
        audioUnit: AVAudioUnit?,
        inputDeviceID: AudioDeviceID,
        inputChannel: Int,
        captureSampleRate: Float64,
        targetOutputDeviceID: AudioDeviceID,
        targetSampleRate: Float64,
        totalOutputChannels: Int,
        subDeviceChannelCounts: [Int]?,
        bufferSize: UInt32,
        ringBuffer: AudioRingBuffer,
        shouldStart: Bool
    ) throws
    func stopAll()
}

/// Production audio backend driving `AVAudioEngine` and `AudioInputCapturer`.
/// Must only be accessed from `AudioQueueWorker.audioQueue`.
final class LiveAudioBackend: AudioBackendControlling, @unchecked Sendable {
    private var engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private var inputCapturer: AudioInputCapturer?

    var activeEngineID: ObjectIdentifier? { ObjectIdentifier(engine) }

    func isComponentAvailable(_ desc: AudioComponentDescription) -> Bool {
        var mutableDesc = desc
        return AudioComponentFindNext(nil, &mutableDesc) != nil
    }

    func instantiateAudioUnit(_ desc: AudioComponentDescription, completion: @escaping @Sendable (AVAudioUnit?, Error?) -> Void) {
        AVAudioUnit.instantiate(with: desc, options: [], completionHandler: completion)
    }

    func preparePassively(audioUnit: AVAudioUnit, ringBuffer: AudioRingBuffer) {
        stopAll()
        let newEngine = AVAudioEngine()
        self.engine = newEngine

        let hardwareFormat = newEngine.outputNode.outputFormat(forBus: 0)
        let sampleRate = hardwareFormat.sampleRate > 0 ? hardwareFormat.sampleRate : 48000.0
        guard let monoFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let stereoFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: false) else {
            return
        }

        if let oldEngine = audioUnit.engine, oldEngine !== newEngine {
            oldEngine.detach(audioUnit)
        }
        if audioUnit.engine !== newEngine {
            newEngine.attach(audioUnit)
        }

        let ringPtr = Unmanaged.passUnretained(ringBuffer)
        let srcNode = AVAudioSourceNode(format: monoFormat) { _, _, frameCount, audioBufferList -> OSStatus in
            let rb = ringPtr.takeUnretainedValue()
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            if let buffer = abl.first, let ptr = buffer.mData?.assumingMemoryBound(to: Float.self) {
                rb.read(into: ptr, count: Int(frameCount))
            }
            return noErr
        }
        self.sourceNode = srcNode
        newEngine.attach(srcNode)
        newEngine.connect(srcNode, to: audioUnit, format: monoFormat)
        newEngine.connect(audioUnit, to: newEngine.mainMixerNode, format: stereoFormat)
        newEngine.connect(newEngine.mainMixerNode, to: newEngine.outputNode, format: stereoFormat)
        newEngine.prepare()
    }

    func configureAndStart(
        audioUnit: AVAudioUnit?,
        inputDeviceID: AudioDeviceID,
        inputChannel: Int,
        captureSampleRate: Float64,
        targetOutputDeviceID: AudioDeviceID,
        targetSampleRate: Float64,
        totalOutputChannels: Int,
        subDeviceChannelCounts: [Int]?,
        bufferSize: UInt32,
        ringBuffer: AudioRingBuffer,
        shouldStart: Bool
    ) throws {
        stopAll()

        guard let au = audioUnit else {
            throw NSError(domain: "LiveAudioBackend", code: -1, userInfo: [NSLocalizedDescriptionKey: "Plugin Audio Unit is not loaded."])
        }

        let newEngine = AVAudioEngine()
        self.engine = newEngine

        let prefill = AudioRingBuffer.targetLatencyFrames(for: bufferSize)
        ringBuffer.setTargetBufferSize(bufferSize)
        ringBuffer.reset(prefillFrames: prefill)

        if let outputUnit = newEngine.outputNode.audioUnit {
            var deviceID = targetOutputDeviceID
            let deviceSize = UInt32(MemoryLayout<AudioDeviceID>.size)
            let devStatus = AudioUnitSetProperty(
                outputUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &deviceID,
                deviceSize
            )
            guard devStatus == noErr else {
                throw NSError(domain: "LiveAudioBackend", code: Int(devStatus), userInfo: [NSLocalizedDescriptionKey: "Failed to bind output device (\(devStatus))."])
            }

            if totalOutputChannels > 0 {
                var channelMap = CoreAudioHelper.createOutputChannelMap(
                    totalChannels: totalOutputChannels,
                    subDeviceChannelCounts: subDeviceChannelCounts
                )
                let mapSize = UInt32(MemoryLayout<Int32>.size * channelMap.count)
                _ = AudioUnitSetProperty(outputUnit, kAudioOutputUnitProperty_ChannelMap, kAudioUnitScope_Output, 0, &channelMap, mapSize)
            }
        }

        let capturer = try AudioInputCapturer(
            deviceID: inputDeviceID,
            inputChannel: inputChannel,
            captureSampleRate: captureSampleRate,
            targetSampleRate: targetSampleRate,
            bufferSize: bufferSize,
            ringBuffer: ringBuffer
        )
        self.inputCapturer = capturer

        if let oldEngine = au.engine, oldEngine !== newEngine {
            oldEngine.detach(au)
        }
        if au.engine !== newEngine {
            newEngine.attach(au)
        }

        guard let monoFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: targetSampleRate,
            channels: 1,
            interleaved: false
        ),
        let stereoFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: targetSampleRate,
            channels: 2,
            interleaved: false
        ) else {
            throw NSError(domain: "LiveAudioBackend", code: -2, userInfo: [NSLocalizedDescriptionKey: "Failed to create PCM audio formats."])
        }

        // Unmanaged pointer is safe because stopAll() always stops the engine before ringBuffer can reset or deallocate.
        let ringPtr = Unmanaged.passUnretained(ringBuffer)
        let srcNode = AVAudioSourceNode(format: monoFormat) { _, _, frameCount, audioBufferList -> OSStatus in
            let rb = ringPtr.takeUnretainedValue()
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            if let buffer = abl.first, let ptr = buffer.mData?.assumingMemoryBound(to: Float.self) {
                rb.read(into: ptr, count: Int(frameCount))
            }
            return noErr
        }
        self.sourceNode = srcNode
        newEngine.attach(srcNode)

        newEngine.connect(srcNode, to: au, format: monoFormat)
        newEngine.connect(au, to: newEngine.mainMixerNode, format: stereoFormat)
        newEngine.connect(newEngine.mainMixerNode, to: newEngine.outputNode, format: stereoFormat)

        newEngine.mainMixerNode.removeTap(onBus: 0)
        newEngine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
            let rb = ringPtr.takeUnretainedValue()
            let (rms, peak) = Self.calculateMetrics(buffer: buffer)
            rb.recordOutputMetrics(rms: rms, peak: peak)
        }

        newEngine.prepare()

        if let outputUnit = newEngine.outputNode.audioUnit, totalOutputChannels > 0 {
            var channelMap = CoreAudioHelper.createOutputChannelMap(
                totalChannels: totalOutputChannels,
                subDeviceChannelCounts: subDeviceChannelCounts
            )
            let mapSize = UInt32(MemoryLayout<Int32>.size * channelMap.count)
            _ = AudioUnitSetProperty(outputUnit, kAudioOutputUnitProperty_ChannelMap, kAudioUnitScope_Output, 0, &channelMap, mapSize)
            _ = AudioUnitSetProperty(outputUnit, kAudioOutputUnitProperty_ChannelMap, kAudioUnitScope_Global, 0, &channelMap, mapSize)
        }

        if shouldStart {
            try capturer.start()
            do {
                try newEngine.start()
            } catch {
                capturer.stop()
                throw error
            }
        }
    }

    func stopAll() {
        inputCapturer?.stop()
        inputCapturer = nil
        engine.mainMixerNode.removeTap(onBus: 0)
        engine.stop()
        engine.reset()
        sourceNode = nil
    }

    private static func calculateMetrics(buffer: AVAudioPCMBuffer) -> (rms: Float, peak: Float) {
        guard let channelData = buffer.floatChannelData else { return (0.0, 0.0) }
        let channelCount = Int(buffer.format.channelCount)
        let frameLength = Int(buffer.frameLength)
        guard channelCount > 0, frameLength > 0 else { return (0.0, 0.0) }

        var maxRMS: Float = 0.0
        var maxPeak: Float = 0.0
        for ch in 0..<channelCount {
            var rms: Float = 0.0
            var peak: Float = 0.0
            vDSP_rmsqv(channelData[ch], 1, &rms, vDSP_Length(frameLength))
            vDSP_maxmgv(channelData[ch], 1, &peak, vDSP_Length(frameLength))
            if rms > maxRMS { maxRMS = rms }
            if peak > maxPeak { maxPeak = peak }
        }
        return (maxRMS, maxPeak)
    }
}

private struct RoutingSnapshot: Sendable {
    let input: AudioDevice?
    let output: AudioDevice?
    let inputChannel: Int
    let bufferSize: UInt32
    let isBypassed: Bool
}

/// Serializes all hardware, CoreAudio aggregate, and `AVAudioEngine` mutations onto `audioQueue`.
private final class AudioQueueWorker: @unchecked Sendable {
    let audioQueue = DispatchQueue(label: "pl.tepper.pluck.audioQueue", qos: .userInitiated)
    private let hardware: AudioHardwareProviding
    private let backend: AudioBackendControlling
    private let ringBuffer: AudioRingBuffer
    private let logger = Logger(subsystem: "pl.tepper.Pluck", category: "AudioEngine")

    private var configVersion: Int = 0
    private var desiredRunning: Bool = false
    private var privateAggregateID: AudioDeviceID? = nil
    private var helixUnit: AVAudioUnit? = nil
    /// The plugin the user chose, tried before the others in `HostedPlugin.preferenceOrder`.
    private var requestedPlugin: HostedPlugin? = nil
    /// Bumped by the main actor on every plugin switch; loads started under an older value are dropped.
    private var pluginGeneration: Int = 0
    private var isLoadingPlugin = false
    private var pendingLoadCompletions: [@Sendable (AVAudioUnit?) -> Void] = []
    private weak var owner: AudioEngineManager?

    init(
        owner: AudioEngineManager,
        hardware: AudioHardwareProviding,
        backend: AudioBackendControlling,
        ringBuffer: AudioRingBuffer
    ) {
        self.owner = owner
        self.hardware = hardware
        self.backend = backend
        self.ringBuffer = ringBuffer
    }

    func activeEngineMatches(_ engineID: ObjectIdentifier?) -> Bool {
        guard let engineID = engineID else { return true }
        return engineID == backend.activeEngineID
    }

    func activatePassively(preferredPlugin: HostedPlugin?, generation: Int) {
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            self.hardware.destroyAllOrphanedAggregateDevices()
            let installed = self.availablePlugins()
            let owner = self.owner
            Task { @MainActor in
                owner?.handleInstalledPluginsOnMain(installed)
            }
            self.requestedPlugin = preferredPlugin
            self.pluginGeneration = generation
            self.loadHelixUnitIfNeeded { _ in }
        }
    }

    /// Unloads the current plugin and loads `plugin`, restarting the engine afterwards if it was meant to be running.
    func switchPlugin(to plugin: HostedPlugin, generation: Int, version: Int, snapshot: RoutingSnapshot) {
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            self.requestedPlugin = plugin
            self.pluginGeneration = generation
            self.configVersion = version
            self.teardownHardware()
            self.helixUnit = nil

            // Any load still in flight belongs to the old generation and will be dropped when it finishes.
            self.isLoadingPlugin = false
            let abandoned = self.pendingLoadCompletions
            self.pendingLoadCompletions = []
            abandoned.forEach { $0(nil) }

            self.loadHelixUnitIfNeeded { [weak self] au in
                guard let self = self, au != nil else { return }
                self.configureAndRun(version: version, snapshot: snapshot)
            }
        }
    }

    func start(version: Int, snapshot: RoutingSnapshot) {
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            self.configVersion = version
            self.desiredRunning = true
            self.configureAndRun(version: version, snapshot: snapshot)
        }
    }

    func reconfigureIfRunning(version: Int, snapshot: RoutingSnapshot) {
        audioQueue.async { [weak self] in
            guard let self = self, self.desiredRunning else { return }
            self.configVersion = version
            self.configureAndRun(version: version, snapshot: snapshot)
        }
    }

    func applyBufferSizeIfRunning(snapshot: RoutingSnapshot) {
        audioQueue.async { [weak self] in
            guard let self = self, self.desiredRunning else { return }
            self.applyHardwareBufferSize(snapshot: snapshot, targetOutputDeviceID: self.privateAggregateID ?? snapshot.output?.deviceID)
        }
    }

    func stop(version: Int) {
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            self.configVersion = version
            self.desiredRunning = false
            self.teardownHardware()
        }
    }

    func stopSynchronously() {
        audioQueue.sync {
            self.configVersion += 1
            self.desiredRunning = false
            self.teardownHardware()
        }
    }

    func handleTopologyChanged() {
        let freshDevices = hardware.getAllDevices()
        let wasDesiredRunning = desiredRunning
        let owner = self.owner
        Task { @MainActor in
            owner?.applyTopologyChangeOnMain(freshDevices: freshDevices, wasDesiredRunning: wasDesiredRunning)
        }
    }

    private func teardownHardware() {
        backend.stopAll()
        if let aggID = privateAggregateID {
            hardware.destroyAggregateDevice(aggID)
            privateAggregateID = nil
        }
    }

    /// Installed plugins, most preferred first.
    private func availablePlugins() -> [HostedPlugin] {
        HostedPlugin.preferenceOrder.filter { backend.isComponentAvailable($0.componentDescription) }
    }

    /// Installed plugins in the order to try them: the requested one first, then the rest by preference.
    private func loadOrder() -> [HostedPlugin] {
        let installed = availablePlugins()
        guard let requested = requestedPlugin, installed.contains(requested) else { return installed }
        return [requested] + installed.filter { $0 != requested }
    }

    /// Loads a plugin unless one is loaded. Callers that arrive while a load is in flight wait for that load.
    private func loadHelixUnitIfNeeded(completion: @escaping @Sendable (AVAudioUnit?) -> Void) {
        if let existing = helixUnit {
            completion(existing)
            return
        }

        pendingLoadCompletions.append(completion)
        guard !isLoadingPlugin else { return }

        let candidates = loadOrder()
        guard !candidates.isEmpty else {
            logger.warning("No supported Audio Unit plugin found on system.")
            let owner = self.owner
            let running = self.desiredRunning
            Task { @MainActor in
                owner?.handleHelixUnavailableOnMain(whileRunning: running)
            }
            finishLoad(with: nil)
            return
        }

        isLoadingPlugin = true
        instantiateFirstLoadable(from: candidates[...], generation: pluginGeneration, lastErrorMessage: nil)
    }

    private func finishLoad(with audioUnit: AVAudioUnit?) {
        isLoadingPlugin = false
        let completions = pendingLoadCompletions
        pendingLoadCompletions = []
        completions.forEach { $0(audioUnit) }
    }

    /// Instantiates the first candidate that loads, falling back to the next one when instantiation fails.
    private func instantiateFirstLoadable(
        from candidates: ArraySlice<HostedPlugin>,
        generation: Int,
        lastErrorMessage: String?
    ) {
        guard generation == pluginGeneration else { return }
        guard let plugin = candidates.first else {
            let msg = lastErrorMessage ?? "Unknown error"
            let owner = self.owner
            Task { @MainActor in
                owner?.handleHelixLoadFailureOnMain(message: "Load failed: \(msg)", generation: generation)
            }
            finishLoad(with: nil)
            return
        }
        let remaining = candidates.dropFirst()

        backend.instantiateAudioUnit(plugin.componentDescription) { [weak self] audioUnit, error in
            guard let self = self else { return }
            self.audioQueue.async {
                guard generation == self.pluginGeneration else {
                    self.logger.info("Discarding \(plugin.displayName, privacy: .public): a different plugin was selected while it loaded.")
                    return
                }
                guard let au = audioUnit else {
                    let msg = error?.localizedDescription ?? "Unknown error"
                    self.logger.error("Failed to instantiate \(plugin.displayName, privacy: .public): \(msg, privacy: .public)")
                    self.instantiateFirstLoadable(from: remaining, generation: generation, lastErrorMessage: msg)
                    return
                }

                self.logger.info("Loaded \(plugin.displayName, privacy: .public) Audio Unit.")
                self.helixUnit = au
                self.backend.preparePassively(audioUnit: au, ringBuffer: self.ringBuffer)
                let owner = self.owner
                Task { @MainActor in
                    owner?.handleHelixLoadedOnMain(unit: au, plugin: plugin, generation: generation)
                    self.audioQueue.async {
                        guard generation == self.pluginGeneration else { return }
                        self.finishLoad(with: au)
                    }
                }
            }
        }
    }

    private func configureAndRun(version: Int, snapshot: RoutingSnapshot) {
        guard configVersion == version, desiredRunning else { return }

        teardownHardware()

        guard let input = snapshot.input, let output = snapshot.output else {
            let owner = self.owner
            Task { @MainActor in
                owner?.handleEngineStartFailureOnMain(version: version, message: "Input or output device not selected.")
            }
            return
        }

        if helixUnit == nil {
            if !availablePlugins().isEmpty {
                loadHelixUnitIfNeeded { [weak self] au in
                    guard let self = self, au != nil else { return }
                    self.configureAndRun(version: version, snapshot: snapshot)
                }
                return
            }
        }

        var targetDeviceID = output.deviceID
        var subChannelCounts: [Int]? = nil

        if output.isMultiOutput {
            let subUIDs = hardware.getSubDeviceUIDs(for: output.deviceID)
            subChannelCounts = subUIDs.compactMap { hardware.getDeviceID(for: $0) }
                .map { hardware.getChannelCount(deviceID: $0, isInput: false) }
            if let aggID = hardware.createMultiOutputAggregate(for: output.deviceID) {
                targetDeviceID = aggID
                privateAggregateID = aggID
            }
        }

        applyHardwareBufferSize(snapshot: snapshot, targetOutputDeviceID: targetDeviceID)

        let nominalOutRate = hardware.getNominalSampleRate(deviceID: targetDeviceID)
        let targetSampleRate: Float64 = (nominalOutRate > 0) ? nominalOutRate : ((output.sampleRate > 0) ? output.sampleRate : 48000.0)

        var captureSampleRate = hardware.getNominalSampleRate(deviceID: input.deviceID)
        if captureSampleRate <= 0 {
            captureSampleRate = input.sampleRate > 0 ? input.sampleRate : targetSampleRate
        }

        if abs(captureSampleRate - targetSampleRate) > 1.0 {
            if hardware.setNominalSampleRate(deviceID: input.deviceID, sampleRate: targetSampleRate) {
                for _ in 0..<12 {
                    Thread.sleep(forTimeInterval: 0.025)
                    guard configVersion == version, desiredRunning else { return }
                    let updated = hardware.getNominalSampleRate(deviceID: input.deviceID)
                    if abs(updated - targetSampleRate) <= 1.0 {
                        captureSampleRate = updated
                        break
                    }
                }
            }
        }

        let totalOutputChannels = hardware.getChannelCount(deviceID: targetDeviceID, isInput: false)

        do {
            try backend.configureAndStart(
                audioUnit: helixUnit,
                inputDeviceID: input.deviceID,
                inputChannel: snapshot.inputChannel,
                captureSampleRate: captureSampleRate,
                targetOutputDeviceID: targetDeviceID,
                targetSampleRate: targetSampleRate,
                totalOutputChannels: totalOutputChannels,
                subDeviceChannelCounts: subChannelCounts,
                bufferSize: snapshot.bufferSize,
                ringBuffer: ringBuffer,
                shouldStart: true
            )

            let inLatency = hardware.getDeviceLatencyFrames(deviceID: input.deviceID, isInput: true)
            let outLatency = hardware.getDeviceLatencyFrames(deviceID: targetDeviceID, isInput: false)
            let effectiveOutBuf = hardware.getBufferSize(deviceID: targetDeviceID)
            let activeBuf = effectiveOutBuf > 0 ? effectiveOutBuf : snapshot.bufferSize
            let ringFrames = UInt32(AudioRingBuffer.targetLatencyFrames(for: activeBuf))
            let totalFrames = Double(inLatency + outLatency + activeBuf + activeBuf + ringFrames)
            let latencyMs = (totalFrames / targetSampleRate) * 1000.0

            let owner = self.owner
            Task { @MainActor in
                owner?.handleEngineStartedOnMain(version: version, latencyMs: latencyMs)
            }
        } catch {
            logger.error("Failed to start audio engine: \(error.localizedDescription, privacy: .public)")
            teardownHardware()
            let errMsg = error.localizedDescription
            let owner = self.owner
            Task { @MainActor in
                owner?.handleEngineStartFailureOnMain(version: version, message: "Start failed: \(errMsg)")
            }
        }
    }

    private func applyHardwareBufferSize(snapshot: RoutingSnapshot, targetOutputDeviceID: AudioDeviceID?) {
        let size = snapshot.bufferSize
        if let output = snapshot.output {
            if output.isMultiOutput {
                for subUID in hardware.getSubDeviceUIDs(for: output.deviceID) {
                    if let subID = hardware.getDeviceID(for: subUID) {
                        _ = hardware.setBufferSize(deviceID: subID, size: size)
                    }
                }
                if let aggID = targetOutputDeviceID {
                    _ = hardware.setBufferSize(deviceID: aggID, size: size)
                }
            } else {
                _ = hardware.setBufferSize(deviceID: output.deviceID, size: size)
            }
        }
        if let input = snapshot.input {
            _ = hardware.setBufferSize(deviceID: input.deviceID, size: size)
        }

        if let output = snapshot.output {
            let actual = hardware.getBufferSize(deviceID: targetOutputDeviceID ?? output.deviceID)
            if actual > 0 && actual != size {
                ringBuffer.setTargetBufferSize(actual)
                let owner = self.owner
                Task { @MainActor in
                    owner?.applyClampedBufferSizeOnMain(actual)
                }
            }
        }
    }
}

/// Manages audio hardware routing, plugin AU hosting and selection, preset persistence, and metering.
@MainActor
public final class AudioEngineManager: ObservableObject {
    public let meterModel = AudioMeterModel()

    @Published public private(set) var engineState: EngineState = .idle
    @Published public private(set) var helixUnit: AVAudioUnit? = nil
    /// The plugin that is loaded, or `nil` while none is.
    @Published public private(set) var activePlugin: HostedPlugin? = nil
    /// Supported plugins found on this Mac, most preferred first. Empty until `activate()` has scanned.
    @Published public private(set) var installedPlugins: [HostedPlugin] = []
    @Published public private(set) var availableDevices: [AudioDevice] = []
    @Published public private(set) var isHelixAvailable: Bool = true
    @Published public private(set) var micPermissionDenied: Bool = false
    @Published public private(set) var estimatedRoundTripLatencyMs: Double? = nil

    public var isRunning: Bool { engineState == .running }
    public var isBusy: Bool { engineState == .loadingPlugin || engineState == .starting }
    public var statusMessage: String {
        if engineState == .ready, let plugin = activePlugin {
            return "\(plugin.displayName) loaded."
        }
        if engineState == .loadingPlugin, let plugin = selectedPlugin {
            return "Loading \(plugin.displayName)..."
        }
        return engineState.statusText
    }

    public var hasAcousticFeedbackRisk: Bool {
        guard let input = selectedInputDevice, let output = selectedOutputDevice else { return false }
        let inIsBuiltIn = input.uid.contains("BuiltInMicrophone") ||
            (input.name.localizedCaseInsensitiveContains("MacBook") && input.name.localizedCaseInsensitiveContains("Microphone"))
        let outIsBuiltIn = output.uid.contains("BuiltInSpeaker") ||
            (output.name.localizedCaseInsensitiveContains("MacBook") && output.name.localizedCaseInsensitiveContains("Speaker"))
        return inIsBuiltIn && outIsBuiltIn
    }

    @Published public var selectedInputDevice: AudioDevice? = nil {
        didSet {
            guard isInitialized, !isSuppressingDidSet else { return }
            logger.info("Selected input device changed: \(self.selectedInputDevice?.name ?? "None", privacy: .public)")
            if let dev = selectedInputDevice {
                userDefaults.set(dev.uid, forKey: Keys.selectedInputUID)
                if selectedInputChannel >= dev.inputChannels {
                    isSuppressingDidSet = true
                    selectedInputChannel = max(0, dev.inputChannels - 1)
                    userDefaults.set(selectedInputChannel, forKey: Keys.selectedInputChannel)
                    isSuppressingDidSet = false
                }
            }
            scheduleReconfigurationIfNeeded()
        }
    }

    @Published public var selectedOutputDevice: AudioDevice? = nil {
        didSet {
            guard isInitialized, !isSuppressingDidSet else { return }
            logger.info("Selected output device changed: \(self.selectedOutputDevice?.name ?? "None", privacy: .public)")
            if let dev = selectedOutputDevice {
                userDefaults.set(dev.uid, forKey: Keys.selectedOutputUID)
            }
            scheduleReconfigurationIfNeeded()
        }
    }

    @Published public var selectedInputChannel: Int = 0 {
        didSet {
            guard isInitialized, !isSuppressingDidSet else { return }
            userDefaults.set(selectedInputChannel, forKey: Keys.selectedInputChannel)
            logger.info("Selected input channel changed: \(self.selectedInputChannel + 1)")
            scheduleReconfigurationIfNeeded()
        }
    }

    @Published public var selectedBufferSize: UInt32 = 128 {
        didSet {
            guard isInitialized, !isSuppressingDidSet else { return }
            userDefaults.set(Int(selectedBufferSize), forKey: Keys.selectedBufferSize)
            logger.info("Selected buffer size changed: \(self.selectedBufferSize)")
            ringBuffer.setTargetBufferSize(selectedBufferSize)
            worker.applyBufferSizeIfRunning(snapshot: currentSnapshot())
        }
    }

    /// The plugin shown in the sidebar's PLUGIN picker. Setting it saves the choice and switches plugins,
    /// restarting the engine if it was running. It follows the loaded plugin, including after a fallback.
    @Published public var selectedPlugin: HostedPlugin? = nil {
        didSet {
            guard isInitialized, !isSuppressingDidSet,
                  let plugin = selectedPlugin, plugin != activePlugin else { return }
            userDefaults.set(plugin.rawValue, forKey: Keys.selectedPlugin)
            logger.info("Selected plugin changed: \(plugin.displayName, privacy: .public)")
            switchToPlugin(plugin)
        }
    }

    @Published public var isBypassed: Bool = false {
        didSet {
            guard isInitialized, !isSuppressingDidSet else { return }
            userDefaults.set(isBypassed, forKey: Keys.isBypassed)
            logger.info("Bypass toggled: \(self.isBypassed)")
            helixUnit?.auAudioUnit.shouldBypassEffect = isBypassed
        }
    }

    public static let availableBufferSizes: [UInt32] = [32, 64, 128, 256, 512]

    private enum Keys {
        static let selectedInputUID = "pluck.selectedInputUID"
        static let selectedOutputUID = "pluck.selectedOutputUID"
        static let selectedInputChannel = "pluck.selectedInputChannel"
        static let selectedBufferSize = "pluck.selectedBufferSize"
        static let isBypassed = "pluck.isBypassed"
        static let selectedPlugin = "pluck.selectedPlugin"
    }

    private let hardware: AudioHardwareProviding
    private let userDefaults: UserDefaults
    private let fileManager: FileManager
    private let customStateDirectoryURL: URL?
    private let logger = Logger(subsystem: "pl.tepper.Pluck", category: "AudioEngine")

    private let ringBuffer = AudioRingBuffer(capacity: 16384)
    private lazy var worker: AudioQueueWorker = {
        AudioQueueWorker(owner: self, hardware: hardware, backend: backendInstance, ringBuffer: ringBuffer)
    }()
    private let backendInstance: AudioBackendControlling

    private var isInitialized = false
    private var isActivated = false
    private var isSuppressingDidSet = false
    private var latestPublishedVersion: Int = 0
    private var pluginGeneration: Int = 0
    private var pendingReconfigWorkItem: DispatchWorkItem?
    private var meterTimer: Timer?
    private var activityToken: NSObjectProtocol? = nil
    private var deviceListenerToken: DeviceListenerToken?
    private var engineConfigObserver: NSObjectProtocol?

    public convenience init(autoActivate: Bool = false) {
        self.init(
            hardware: SystemAudioHardware(),
            backend: nil,
            userDefaults: .standard,
            fileManager: .default,
            stateDirectoryURL: nil,
            autoActivate: autoActivate
        )
    }

    init(
        hardware: AudioHardwareProviding,
        backend: AudioBackendControlling?,
        userDefaults: UserDefaults = .standard,
        fileManager: FileManager = .default,
        stateDirectoryURL: URL? = nil,
        autoActivate: Bool = false
    ) {
        self.hardware = hardware
        self.backendInstance = backend ?? LiveAudioBackend()
        self.userDefaults = userDefaults
        self.fileManager = fileManager
        self.customStateDirectoryURL = stateDirectoryURL

        let devices = hardware.getAllDevices()
        self.availableDevices = devices

        let savedInUID = userDefaults.string(forKey: Keys.selectedInputUID)
        let savedOutUID = userDefaults.string(forKey: Keys.selectedOutputUID)
        let savedChannel = userDefaults.object(forKey: Keys.selectedInputChannel) as? Int
        let savedBufferSize = userDefaults.object(forKey: Keys.selectedBufferSize) as? Int
        let savedBypass = userDefaults.object(forKey: Keys.isBypassed) as? Bool

        let defaultInID = hardware.getDefaultDeviceID(isInput: true)
        let defaultOutID = hardware.getDefaultDeviceID(isInput: false)

        self.selectedInputDevice = devices.first(where: { $0.uid == savedInUID })
            ?? devices.first(where: { $0.deviceID == defaultInID })
            ?? devices.first(where: { $0.inputChannels > 0 })

        self.selectedOutputDevice = devices.first(where: { $0.uid == savedOutUID })
            ?? devices.first(where: { $0.deviceID == defaultOutID })
            ?? devices.first(where: { $0.outputChannels > 0 })

        if let ch = savedChannel, let dev = selectedInputDevice, ch >= 0, ch < dev.inputChannels {
            self.selectedInputChannel = ch
        }
        if let buf = savedBufferSize, buf > 0 {
            self.selectedBufferSize = UInt32(buf)
        }
        if let bypass = savedBypass {
            self.isBypassed = bypass
        }

        self.ringBuffer.setTargetBufferSize(self.selectedBufferSize)
        self.isInitialized = true

        if autoActivate {
            activate()
        }
    }

    deinit {
        meterTimer?.invalidate()
        deviceListenerToken?.invalidate()
        if let observer = engineConfigObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Persistence

    /// Location of the saved preset for `plugin`. Each plugin has its own file, since their states are not interchangeable.
    public func pluginStateURL(for plugin: HostedPlugin) -> URL? {
        let baseDir: URL
        if let custom = customStateDirectoryURL {
            baseDir = custom
        } else {
            guard let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
                return nil
            }
            baseDir = appSupport.appendingPathComponent("Pluck", isDirectory: true)
        }
        if !fileManager.fileExists(atPath: baseDir.path) {
            try? fileManager.createDirectory(at: baseDir, withIntermediateDirectories: true)
        }
        return baseDir.appendingPathComponent(plugin.presetFileName)
    }

    /// Saves the active plugin's full state to that plugin's preset file.
    public func savePluginState() {
        guard let au = helixUnit?.auAudioUnit,
              let plugin = activePlugin,
              let state = au.fullState,
              let url = pluginStateURL(for: plugin) else { return }
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0)
            try data.write(to: url, options: .atomic)
            logger.info("Saved plugin preset state to \(url.path, privacy: .public)")
        } catch {
            logger.error("Failed to save plugin preset state: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Restores `plugin`'s saved preset (if any) into `unit` and applies the bypass setting.
    public func restorePluginState(to unit: AVAudioUnit, plugin: HostedPlugin) {
        if let url = pluginStateURL(for: plugin), fileManager.fileExists(atPath: url.path) {
            do {
                let data = try Data(contentsOf: url)
                if let state = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
                    unit.auAudioUnit.fullState = state
                    logger.info("Restored plugin preset state from \(url.path, privacy: .public)")
                }
            } catch {
                logger.error("Failed to restore plugin preset state: \(error.localizedDescription, privacy: .public)")
            }
        }
        unit.auAudioUnit.shouldBypassEffect = isBypassed
    }

    // MARK: - Lifecycle

    /// Passively activates device listeners, scans for supported plugins and loads the chosen plugin's editor, without mutating hardware settings.
    public func activate() {
        guard !isActivated else { return }
        isActivated = true
        logger.info("Activating AudioEngineManager...")

        let authStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        if authStatus == .denied || authStatus == .restricted {
            micPermissionDenied = true
        }

        let currentWorker = worker
        deviceListenerToken = hardware.addDevicesListener(queue: currentWorker.audioQueue) {
            currentWorker.handleTopologyChanged()
        }

        engineConfigObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: nil,
            queue: nil
        ) { notification in
            let changedEngineID = notification.object.map { ObjectIdentifier($0 as AnyObject) }
            currentWorker.audioQueue.async {
                guard currentWorker.activeEngineMatches(changedEngineID) else { return }
                currentWorker.handleTopologyChanged()
            }
        }

        engineState = .loadingPlugin
        let savedPlugin = userDefaults.string(forKey: Keys.selectedPlugin).flatMap(HostedPlugin.init(rawValue:))
        currentWorker.activatePassively(preferredPlugin: savedPlugin, generation: pluginGeneration)
    }

    public func checkAndRequestMicrophoneAccess(completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            micPermissionDenied = false
            completion(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                Task { @MainActor in
                    self.micPermissionDenied = !granted
                    if !granted {
                        self.engineState = .error("Microphone access denied in System Settings.")
                    }
                    completion(granted)
                }
            }
        case .denied, .restricted:
            micPermissionDenied = true
            engineState = .error("Microphone access denied in System Settings.")
            completion(false)
        @unknown default:
            completion(false)
        }
    }

    public func startEngine() {
        guard !isRunning else { return }
        activate()

        checkAndRequestMicrophoneAccess { [weak self] granted in
            guard let self = self, granted else { return }
            self.pendingReconfigWorkItem?.cancel()
            self.pendingReconfigWorkItem = nil

            let snapshot = self.currentSnapshot()
            self.latestPublishedVersion += 1
            let version = self.latestPublishedVersion
            self.logger.info("Starting audio engine (version \(version))...")
            self.engineState = .starting
            self.worker.start(version: version, snapshot: snapshot)
        }
    }

    public func stopEngine() {
        pendingReconfigWorkItem?.cancel()
        pendingReconfigWorkItem = nil
        savePluginState()

        latestPublishedVersion += 1
        let version = latestPublishedVersion

        stopMeterTimer()
        endActivityAssertion()
        estimatedRoundTripLatencyMs = nil
        engineState = (helixUnit != nil) ? .ready : .idle

        worker.stop(version: version)
    }

    /// Synchronously stops audio hardware and cleans up private aggregates before app termination.
    public func stopEngineSynchronouslyForTermination() {
        pendingReconfigWorkItem?.cancel()
        pendingReconfigWorkItem = nil
        savePluginState()
        stopMeterTimer()
        endActivityAssertion()
        worker.stopSynchronously()
    }

    public func toggleBypass() {
        isBypassed.toggle()
    }

    /// Returns a diagnostic summary string suitable for GitHub bug reports.
    public func buildDiagnosticsReport() -> String {
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        let buildNumber = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown"
        let latencyText = estimatedRoundTripLatencyMs.map { String(format: "%.2f ms", $0) } ?? "N/A"
        return """
        Pluck Diagnostics
        - App Version: \(appVersion) (\(buildNumber))
        - macOS: \(osVersion)
        - Engine State: \(engineState.statusText)
        - Plugin Available: \(isHelixAvailable)
        - Plugin: \(activePlugin?.displayName ?? "None")
        - Installed Plugins: \(installedPlugins.isEmpty ? "None" : installedPlugins.map(\.displayName).joined(separator: ", "))
        - Input Device: \(selectedInputDevice?.name ?? "None") [\(selectedInputDevice?.uid ?? "-")] (Ch \(selectedInputChannel + 1), \(Int(selectedInputDevice?.sampleRate ?? 0)) Hz)
        - Output Device: \(selectedOutputDevice?.name ?? "None") [\(selectedOutputDevice?.uid ?? "-")] (\(Int(selectedOutputDevice?.sampleRate ?? 0)) Hz, multiOut=\(selectedOutputDevice?.isMultiOutput ?? false))
        - Buffer Size: \(selectedBufferSize) samples
        - Est. Round-Trip Latency: \(latencyText)
        - Bypassed: \(isBypassed)
        """
    }

    // MARK: - Worker Callbacks (@MainActor)

    fileprivate func handleHelixUnavailableOnMain(whileRunning: Bool) {
        isHelixAvailable = false
        if !whileRunning {
            engineState = .error("No supported plugin installed.")
        }
    }

    fileprivate func handleInstalledPluginsOnMain(_ installed: [HostedPlugin]) {
        installedPlugins = installed
    }

    fileprivate func handleHelixLoadFailureOnMain(message: String, generation: Int) {
        guard generation == pluginGeneration else { return }
        engineState = .error(message)
    }

    fileprivate func handleHelixLoadedOnMain(unit: AVAudioUnit, plugin: HostedPlugin, generation: Int) {
        guard generation == pluginGeneration else { return }
        isHelixAvailable = true
        restorePluginState(to: unit, plugin: plugin)
        activePlugin = plugin
        isSuppressingDidSet = true
        selectedPlugin = plugin
        isSuppressingDidSet = false
        helixUnit = unit
        if engineState == .loadingPlugin {
            engineState = .ready
        }
    }

    fileprivate func handleEngineStartedOnMain(version: Int, latencyMs: Double) {
        guard latestPublishedVersion == version else { return }
        logger.info("Audio engine active (est. latency \(latencyMs, format: .fixed(precision: 1)) ms).")
        estimatedRoundTripLatencyMs = latencyMs
        beginActivityAssertion()
        startMeterTimer()
        engineState = .running
    }

    fileprivate func handleEngineStartFailureOnMain(version: Int, message: String) {
        guard latestPublishedVersion == version else { return }
        estimatedRoundTripLatencyMs = nil
        engineState = .error(message)
    }

    fileprivate func applyClampedBufferSizeOnMain(_ actual: UInt32) {
        isSuppressingDidSet = true
        selectedBufferSize = actual
        userDefaults.set(Int(actual), forKey: Keys.selectedBufferSize)
        isSuppressingDidSet = false
    }

    fileprivate func applyTopologyChangeOnMain(freshDevices: [AudioDevice], wasDesiredRunning: Bool) {
        availableDevices = freshDevices

        let currentIn = selectedInputDevice
        let currentOut = selectedOutputDevice

        var missingName: String? = nil
        var updatedIn = currentIn
        var updatedOut = currentOut

        if let curIn = currentIn {
            if let match = freshDevices.first(where: { $0.uid == curIn.uid }) {
                updatedIn = match
            } else {
                missingName = curIn.name
                updatedIn = freshDevices.first(where: { $0.inputChannels > 0 })
            }
        }

        if let curOut = currentOut {
            if let match = freshDevices.first(where: { $0.uid == curOut.uid }) {
                updatedOut = match
            } else {
                if missingName == nil { missingName = curOut.name }
                updatedOut = freshDevices.first(where: { $0.outputChannels > 0 })
            }
        }

        isSuppressingDidSet = true
        selectedInputDevice = updatedIn
        selectedOutputDevice = updatedOut
        if let dev = updatedIn, selectedInputChannel >= dev.inputChannels {
            selectedInputChannel = max(0, dev.inputChannels - 1)
        }
        isSuppressingDidSet = false

        if let disconnected = missingName, wasDesiredRunning {
            // Acoustic safety: never auto-switch to built-in mic while live!
            pendingReconfigWorkItem?.cancel()
            pendingReconfigWorkItem = nil
            latestPublishedVersion += 1
            let version = latestPublishedVersion
            stopMeterTimer()
            endActivityAssertion()
            estimatedRoundTripLatencyMs = nil
            engineState = .error("Audio device '\(disconnected)' disconnected. Engine stopped.")
            worker.stop(version: version)
        }
    }

    // MARK: - Private MainActor Helpers

    private func currentSnapshot() -> RoutingSnapshot {
        RoutingSnapshot(
            input: selectedInputDevice,
            output: selectedOutputDevice,
            inputChannel: selectedInputChannel,
            bufferSize: selectedBufferSize,
            isBypassed: isBypassed
        )
    }

    /// Saves the current plugin's preset, unloads it and asks the worker to load `plugin`.
    private func switchToPlugin(_ plugin: HostedPlugin) {
        guard isActivated else { return }
        savePluginState()

        pendingReconfigWorkItem?.cancel()
        pendingReconfigWorkItem = nil
        pluginGeneration += 1
        latestPublishedVersion += 1
        let version = latestPublishedVersion

        stopMeterTimer()
        endActivityAssertion()
        estimatedRoundTripLatencyMs = nil
        helixUnit = nil
        activePlugin = nil
        engineState = .loadingPlugin

        worker.switchPlugin(to: plugin, generation: pluginGeneration, version: version, snapshot: currentSnapshot())
    }

    private func scheduleReconfigurationIfNeeded() {
        guard isActivated else { return }
        pendingReconfigWorkItem?.cancel()

        let snapshot = currentSnapshot()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.latestPublishedVersion += 1
            let version = self.latestPublishedVersion
            let wasLive = self.isRunning || self.engineState == .starting
            if wasLive {
                self.stopMeterTimer()
                self.endActivityAssertion()
                self.engineState = .starting
            }
            self.worker.reconfigureIfRunning(version: version, snapshot: snapshot)
        }
        pendingReconfigWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(50), execute: workItem)
    }

    private func beginActivityAssertion() {
        guard activityToken == nil else { return }
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "Live Audio Hosting"
        )
    }

    private func endActivityAssertion() {
        if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
            activityToken = nil
        }
    }

    private func startMeterTimer() {
        meterTimer?.invalidate()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, self.isRunning else { return }
                let (inRMS, inPeak) = self.ringBuffer.consumeInputMetrics()
                let (outRMS, outPeak) = self.ringBuffer.consumeOutputMetrics()
                self.meterModel.update(inputRMS: inRMS, inputPeak: inPeak, outputRMS: outRMS, outputPeak: outPeak)
            }
        }
    }

    private func stopMeterTimer() {
        meterTimer?.invalidate()
        meterTimer = nil
        meterModel.reset()
    }
}
