import Foundation
import AVFoundation
import CoreAudio
import AudioToolbox
import Accelerate
import os

/// Tracks an audio device that dropped while Pluck was open so it can be displayed and restored.
public struct DisconnectedAudioDevice: Equatable, Sendable {
    public let uid: String
    public let name: String
    public let inputChannel: Int?

    public init(uid: String, name: String, inputChannel: Int? = nil) {
        self.uid = uid
        self.name = name
        self.inputChannel = inputChannel
    }
}

/// Strongly typed lifecycle state for `AudioEngineManager`.
public enum EngineState: Equatable, Sendable {
    case idle
    case loadingPlugin(SupportedPlugin)
    case ready(SupportedPlugin, stoppedForSwitch: Bool)
    case waitingForSavedDevice
    case waitingForReconnect(String)
    case autoStartSkipped(String)
    case starting
    case running
    case error(String)

    public var statusText: String {
        switch self {
        case .idle:
            return "Ready. Select devices and Start Engine."
        case .loadingPlugin(let plugin):
            return "Loading \(plugin.displayName)..."
        case .ready(let plugin, let stoppedForSwitch):
            if stoppedForSwitch {
                return "\(plugin.displayName) loaded — press Ctrl+Space to resume."
            }
            return "\(plugin.displayName) loaded."
        case .waitingForSavedDevice:
            return "Waiting for saved audio device to connect…"
        case .waitingForReconnect(let deviceName):
            return "Waiting for \(deviceName) to reconnect…"
        case .autoStartSkipped(let message):
            return message
        case .starting:
            return "Starting Audio Engine..."
        case .running:
            return "Engine active."
        case .error(let message):
            return message
        }
    }

    public var isLoadingPlugin: Bool {
        if case .loadingPlugin = self { return true }
        return false
    }

    public var isError: Bool {
        if case .error = self { return true }
        return false
    }
}

/// Active audio input-to-engine transport path.
public enum AudioTransportMode: Equatable, Sendable {
    case direct
    case buffered(fallbackReason: String? = nil)

    public var isDirect: Bool {
        if case .direct = self { return true }
        return false
    }

    public var badgeText: String {
        switch self {
        case .direct:
            return "Direct"
        case .buffered:
            return "Buffered"
        }
    }

    public var diagnosticsText: String {
        switch self {
        case .direct:
            return "Direct (single-device duplex, ring buffer bypassed)"
        case .buffered(let fallbackReason):
            if let reason = fallbackReason, !reason.isEmpty {
                return "Buffered (ring buffer fallback: \(reason))"
            }
            return "Buffered (ring buffer)"
        }
    }

    public static func canAttemptDirect(
        inputDeviceID: AudioDeviceID,
        targetOutputDeviceID: AudioDeviceID,
        isMultiOutput: Bool,
        captureSampleRate: Float64,
        targetSampleRate: Float64
    ) -> Bool {
        !isMultiOutput &&
            inputDeviceID != 0 &&
            inputDeviceID == targetOutputDeviceID &&
            abs(captureSampleRate - targetSampleRate) <= 1.0
    }

    public static func estimatedRoundTripLatencyMs(
        inputLatencyFrames: UInt32,
        outputLatencyFrames: UInt32,
        bufferSize: UInt32,
        sampleRate: Float64,
        transportMode: AudioTransportMode,
        pluginLatencySeconds: TimeInterval
    ) -> (totalMs: Double, pluginMs: Double) {
        let ringFrames = transportMode.isDirect ? 0 : UInt32(AudioRingBuffer.targetLatencyFrames(for: bufferSize))
        let totalFrames = Double(inputLatencyFrames + outputLatencyFrames + bufferSize + bufferSize + ringFrames)
        let hardwareMs = sampleRate > 0 ? (totalFrames / sampleRate) * 1000.0 : 0.0
        let pluginMs = max(0.0, pluginLatencySeconds * 1000.0)
        return (hardwareMs + pluginMs, pluginMs)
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

/// Abstraction over microphone permission for hermetic unit testing.
protocol MicrophonePermissionProviding: Sendable {
    func authorizationStatus() -> AVAuthorizationStatus
    func requestAccess(completion: @escaping @Sendable (Bool) -> Void)
}

/// Live microphone permission backed by `AVCaptureDevice`.
struct SystemMicrophonePermission: MicrophonePermissionProviding {
    func authorizationStatus() -> AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }

    func requestAccess(completion: @escaping @Sendable (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio, completionHandler: completion)
    }
}

/// Abstraction over `AVAudioEngine` + `AudioInputCapturer` graph lifecycle for deterministic testing.
protocol AudioBackendControlling: AnyObject, Sendable {
    var activeEngineID: ObjectIdentifier? { get }
    var isEngineRunning: Bool { get }
    func isComponentAvailable(_ desc: AudioComponentDescription) -> Bool
    func instantiateAudioUnit(_ desc: AudioComponentDescription, completion: @escaping @Sendable (AVAudioUnit?, Error?) -> Void)
    func preparePassively(audioUnit: AVAudioUnit, ringBuffer: AudioRingBuffer, inputGainDB: Float, inputMuted: Bool, outputGainDB: Float)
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
        dspLoadMetrics: DSPLoadMetrics,
        inputGainDB: Float,
        inputMuted: Bool,
        outputGainDB: Float,
        preferDirectMode: Bool,
        shouldStart: Bool
    ) throws -> AudioTransportMode
    func setInputGain(gainDB: Float, isMuted: Bool)
    func setOutputGainDB(_ gainDB: Float)
    func stopAll()
    func midiScheduleBlock(for audioUnit: AVAudioUnit?) -> AUScheduleMIDIEventBlock?
}

extension AudioBackendControlling {
    func midiScheduleBlock(for audioUnit: AVAudioUnit?) -> AUScheduleMIDIEventBlock? {
        audioUnit?.auAudioUnit.scheduleMIDIEventBlock
    }
}

/// Production audio backend driving `AVAudioEngine` and `AudioInputCapturer`.
/// Must only be accessed from `AudioQueueWorker.audioQueue`.
final class LiveAudioBackend: AudioBackendControlling, @unchecked Sendable {
    private let logger = Logger(subsystem: "pl.tepper.Pluck", category: "AudioBackend")
    private var engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private var inputSelectNode: AVAudioUnitEffect?
    private var inputGainNode: AVAudioUnitEffect?
    private var inputGainUnit: InputGainAudioUnit?
    private var gainNode: AVAudioUnitEffect?
    private var gainUnit: RampedGainAudioUnit?
    private var inputCapturer: AudioInputCapturer?

    deinit {
        stopAll()
    }

    var activeEngineID: ObjectIdentifier? { ObjectIdentifier(engine) }
    var isEngineRunning: Bool { engine.isRunning }

    func isComponentAvailable(_ desc: AudioComponentDescription) -> Bool {
        var mutableDesc = desc
        var component = AudioComponentFindNext(nil, &mutableDesc)
        var foundRegistered = false
        while let current = component {
            foundRegistered = true
            var actualDesc = AudioComponentDescription()
            if AudioComponentGetDescription(current, &actualDesc) == noErr,
               (actualDesc.componentFlags & AudioComponentFlags.isV3AudioUnit.rawValue) != 0 {
                return true
            }
            component = AudioComponentFindNext(current, &mutableDesc)
        }
        guard foundRegistered else { return false }
        return AudioComponentBundleLocator.hasInstalledBundle(matching: desc)
    }

    func instantiateAudioUnit(_ desc: AudioComponentDescription, completion: @escaping @Sendable (AVAudioUnit?, Error?) -> Void) {
        // In-process, so the editor resizes in step with Pluck's own layout (an out-of-process
        // editor is a remote view that can't keep up with the sidebar slide). Helix Native and
        // Helix Stadium Native share Objective-C class names, so only one of them is ever loaded
        // per process: switching to the other relaunches Pluck (see `relaunchHandler`).
        AVAudioUnit.instantiate(with: desc, options: [], completionHandler: completion)
    }

    func preparePassively(audioUnit: AVAudioUnit, ringBuffer: AudioRingBuffer, inputGainDB: Float, inputMuted: Bool, outputGainDB: Float) {
        stopAll()
        let newEngine = AVAudioEngine()
        self.engine = newEngine

        let hardwareFormat = newEngine.outputNode.outputFormat(forBus: 0)
        let sampleRate = hardwareFormat.sampleRate > 0 ? hardwareFormat.sampleRate : 48000.0
        guard let (monoFormat, stereoFormat) = try? Self.makeMonoStereoFormats(sampleRate: sampleRate) else {
            return
        }

        let srcNode = makeRingBufferSourceNode(format: monoFormat, ringBuffer: ringBuffer)
        attachProcessingChain(
            in: newEngine,
            upstreamNode: srcNode,
            audioUnit: audioUnit,
            monoFormat: monoFormat,
            stereoFormat: stereoFormat,
            inputGainDB: inputGainDB,
            inputMuted: inputMuted,
            outputGainDB: outputGainDB,
            inputMeterRingBuffer: nil,
            dspLoadMetrics: nil
        )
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
        dspLoadMetrics: DSPLoadMetrics,
        inputGainDB: Float,
        inputMuted: Bool,
        outputGainDB: Float,
        preferDirectMode: Bool,
        shouldStart: Bool
    ) throws -> AudioTransportMode {
        guard let au = audioUnit else {
            stopAll()
            throw NSError(domain: "LiveAudioBackend", code: -1, userInfo: [NSLocalizedDescriptionKey: "Audio Unit plugin is not loaded."])
        }

        if preferDirectMode {
            do {
                try configureDirectMode(
                    audioUnit: au,
                    inputDeviceID: inputDeviceID,
                    inputChannel: inputChannel,
                    targetOutputDeviceID: targetOutputDeviceID,
                    targetSampleRate: targetSampleRate,
                    totalOutputChannels: totalOutputChannels,
                    subDeviceChannelCounts: subDeviceChannelCounts,
                    bufferSize: bufferSize,
                    ringBuffer: ringBuffer,
                    dspLoadMetrics: dspLoadMetrics,
                    inputGainDB: inputGainDB,
                    inputMuted: inputMuted,
                    outputGainDB: outputGainDB,
                    shouldStart: shouldStart
                )
                return .direct
            } catch {
                logger.warning("Direct duplex mode failed (\(error.localizedDescription, privacy: .public)); falling back to ring buffer.")
                if let attachedEngine = au.engine {
                    attachedEngine.detach(au)
                }
                stopAll()
                try configureBufferedMode(
                    audioUnit: au,
                    inputDeviceID: inputDeviceID,
                    inputChannel: inputChannel,
                    captureSampleRate: captureSampleRate,
                    targetOutputDeviceID: targetOutputDeviceID,
                    targetSampleRate: targetSampleRate,
                    totalOutputChannels: totalOutputChannels,
                    subDeviceChannelCounts: subDeviceChannelCounts,
                    bufferSize: bufferSize,
                    ringBuffer: ringBuffer,
                    dspLoadMetrics: dspLoadMetrics,
                    inputGainDB: inputGainDB,
                    inputMuted: inputMuted,
                    outputGainDB: outputGainDB,
                    shouldStart: shouldStart
                )
                return .buffered(fallbackReason: error.localizedDescription)
            }
        }

        try configureBufferedMode(
            audioUnit: au,
            inputDeviceID: inputDeviceID,
            inputChannel: inputChannel,
            captureSampleRate: captureSampleRate,
            targetOutputDeviceID: targetOutputDeviceID,
            targetSampleRate: targetSampleRate,
            totalOutputChannels: totalOutputChannels,
            subDeviceChannelCounts: subDeviceChannelCounts,
            bufferSize: bufferSize,
            ringBuffer: ringBuffer,
            dspLoadMetrics: dspLoadMetrics,
            inputGainDB: inputGainDB,
            inputMuted: inputMuted,
            outputGainDB: outputGainDB,
            shouldStart: shouldStart
        )
        return .buffered(fallbackReason: nil)
    }

    private func configureDirectMode(
        audioUnit au: AVAudioUnit,
        inputDeviceID: AudioDeviceID,
        inputChannel: Int,
        targetOutputDeviceID: AudioDeviceID,
        targetSampleRate: Float64,
        totalOutputChannels: Int,
        subDeviceChannelCounts: [Int]?,
        bufferSize: UInt32,
        ringBuffer: AudioRingBuffer,
        dspLoadMetrics: DSPLoadMetrics,
        inputGainDB: Float,
        inputMuted: Bool,
        outputGainDB: Float,
        shouldStart: Bool
    ) throws {
        stopAll()

        let newEngine = AVAudioEngine()
        self.engine = newEngine

        ringBuffer.setTargetBufferSize(bufferSize)
        ringBuffer.reset(prefillFrames: 0)
        dspLoadMetrics.reset()

        // Bind output hardware device FIRST before touching inputNode so CoreAudio does not
        // bind inputNode to the macOS default input and create a hidden aggregate device.
        guard let outputUnit = newEngine.outputNode.audioUnit else {
            throw NSError(domain: "LiveAudioBackend", code: -10, userInfo: [NSLocalizedDescriptionKey: "Output audio unit unavailable for direct mode."])
        }

        try bindOutputDevice(
            on: outputUnit,
            deviceID: targetOutputDeviceID,
            totalOutputChannels: totalOutputChannels,
            subDeviceChannelCounts: subDeviceChannelCounts
        )

        let deviceSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        let inputNode = newEngine.inputNode
        if let inputUnit = inputNode.audioUnit {
            var currentInputDevice: AudioDeviceID = 0
            var currentSize = deviceSize
            let readStatus = AudioUnitGetProperty(
                inputUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &currentInputDevice,
                &currentSize
            )
            if readStatus != noErr || currentInputDevice != inputDeviceID {
                var inDeviceID = inputDeviceID
                let inDevStatus = AudioUnitSetProperty(
                    inputUnit,
                    kAudioOutputUnitProperty_CurrentDevice,
                    kAudioUnitScope_Global,
                    0,
                    &inDeviceID,
                    deviceSize
                )
                guard inDevStatus == noErr else {
                    throw NSError(domain: "LiveAudioBackend", code: Int(inDevStatus), userInfo: [NSLocalizedDescriptionKey: "Failed to bind input device for direct mode (\(inDevStatus))."])
                }
            }
        }

        let hwInputFormat = inputNode.outputFormat(forBus: 0)
        guard hwInputFormat.sampleRate > 0 else {
            throw NSError(domain: "LiveAudioBackend", code: -11, userInfo: [NSLocalizedDescriptionKey: "Direct input format has invalid sample rate."])
        }
        guard abs(hwInputFormat.sampleRate - targetSampleRate) <= 1.0 else {
            throw NSError(domain: "LiveAudioBackend", code: -12, userInfo: [NSLocalizedDescriptionKey: "Direct input sample rate (\(Int(hwInputFormat.sampleRate)) Hz) differs from output (\(Int(targetSampleRate)) Hz)."])
        }
        guard hwInputFormat.channelCount > 0 else {
            throw NSError(domain: "LiveAudioBackend", code: -13, userInfo: [NSLocalizedDescriptionKey: "Direct input format has no channels."])
        }
        guard inputChannel >= 0 && inputChannel < Int(hwInputFormat.channelCount) else {
            throw NSError(domain: "LiveAudioBackend", code: -14, userInfo: [NSLocalizedDescriptionKey: "Selected input channel #\(inputChannel + 1) exceeds direct input channels (\(hwInputFormat.channelCount))."])
        }
        guard hwInputFormat.commonFormat == .pcmFormatFloat32 && !hwInputFormat.isInterleaved else {
            throw NSError(domain: "LiveAudioBackend", code: -15, userInfo: [NSLocalizedDescriptionKey: "Unsupported direct input PCM format."])
        }

        let (monoFormat, stereoFormat) = try Self.makeMonoStereoFormats(sampleRate: targetSampleRate)

        let inGain = InputGainAudioUnit.makeNode(
            initialGainDB: inputGainDB,
            isMuted: inputMuted,
            ringBuffer: ringBuffer
        )
        let selectPair = try InputChannelSelectAudioUnit.makeNode(
            inputFormat: hwInputFormat,
            monoFormat: monoFormat,
            inputChannel: inputChannel,
            ringBuffer: inGain == nil ? ringBuffer : nil
        )
        self.inputSelectNode = selectPair.node
        newEngine.attach(selectPair.node)
        newEngine.connect(inputNode, to: selectPair.node, fromBus: 0, toBus: 0, format: hwInputFormat)

        attachProcessingChain(
            in: newEngine,
            upstreamNode: selectPair.node,
            audioUnit: au,
            monoFormat: monoFormat,
            stereoFormat: stereoFormat,
            existingInputGain: inGain,
            inputGainDB: inputGainDB,
            inputMuted: inputMuted,
            outputGainDB: outputGainDB,
            inputMeterRingBuffer: ringBuffer,
            dspLoadMetrics: dspLoadMetrics
        )
        installOutputMetricsTap(on: newEngine, ringBuffer: ringBuffer)
        newEngine.prepare()

        // Only apply on output scope in direct mode so input bus 1 is never affected.
        applyOutputChannelMap(
            to: outputUnit,
            totalOutputChannels: totalOutputChannels,
            subDeviceChannelCounts: subDeviceChannelCounts,
            includeGlobalScope: false
        )

        if shouldStart {
            try newEngine.start()
        }
    }

    private func configureBufferedMode(
        audioUnit au: AVAudioUnit,
        inputDeviceID: AudioDeviceID,
        inputChannel: Int,
        captureSampleRate: Float64,
        targetOutputDeviceID: AudioDeviceID,
        targetSampleRate: Float64,
        totalOutputChannels: Int,
        subDeviceChannelCounts: [Int]?,
        bufferSize: UInt32,
        ringBuffer: AudioRingBuffer,
        dspLoadMetrics: DSPLoadMetrics,
        inputGainDB: Float,
        inputMuted: Bool,
        outputGainDB: Float,
        shouldStart: Bool
    ) throws {
        stopAll()

        let newEngine = AVAudioEngine()
        self.engine = newEngine

        let prefill = AudioRingBuffer.targetLatencyFrames(for: bufferSize)
        ringBuffer.setTargetBufferSize(bufferSize)
        ringBuffer.reset(prefillFrames: prefill)
        dspLoadMetrics.reset()

        if let outputUnit = newEngine.outputNode.audioUnit {
            try bindOutputDevice(
                on: outputUnit,
                deviceID: targetOutputDeviceID,
                totalOutputChannels: totalOutputChannels,
                subDeviceChannelCounts: subDeviceChannelCounts
            )
        }

        let inGain = InputGainAudioUnit.makeNode(
            initialGainDB: inputGainDB,
            isMuted: inputMuted,
            ringBuffer: ringBuffer
        )

        let capturer = try AudioInputCapturer(
            deviceID: inputDeviceID,
            inputChannel: inputChannel,
            captureSampleRate: captureSampleRate,
            targetSampleRate: targetSampleRate,
            bufferSize: bufferSize,
            ringBuffer: ringBuffer,
            recordMetrics: inGain == nil
        )
        self.inputCapturer = capturer

        let (monoFormat, stereoFormat) = try Self.makeMonoStereoFormats(sampleRate: targetSampleRate)
        let srcNode = makeRingBufferSourceNode(format: monoFormat, ringBuffer: ringBuffer)

        attachProcessingChain(
            in: newEngine,
            upstreamNode: srcNode,
            audioUnit: au,
            monoFormat: monoFormat,
            stereoFormat: stereoFormat,
            existingInputGain: inGain,
            inputGainDB: inputGainDB,
            inputMuted: inputMuted,
            outputGainDB: outputGainDB,
            inputMeterRingBuffer: ringBuffer,
            dspLoadMetrics: dspLoadMetrics
        )
        installOutputMetricsTap(on: newEngine, ringBuffer: ringBuffer)
        newEngine.prepare()

        // Buffered mode owns no input bus on outputNode, so mirror the channel map onto global scope too.
        if let outputUnit = newEngine.outputNode.audioUnit {
            applyOutputChannelMap(
                to: outputUnit,
                totalOutputChannels: totalOutputChannels,
                subDeviceChannelCounts: subDeviceChannelCounts,
                includeGlobalScope: true
            )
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

    private static func makeMonoStereoFormats(sampleRate: Float64) throws -> (mono: AVAudioFormat, stereo: AVAudioFormat) {
        guard let monoFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: false
        ),
        let stereoFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 2,
            interleaved: false
        ) else {
            throw NSError(domain: "LiveAudioBackend", code: -2, userInfo: [NSLocalizedDescriptionKey: "Failed to create PCM audio formats."])
        }
        return (monoFormat, stereoFormat)
    }

    private func makeRingBufferSourceNode(format: AVAudioFormat, ringBuffer: AudioRingBuffer) -> AVAudioSourceNode {
        // Unmanaged pointer is safe because stopAll() (and deinit) stops the engine before ringBuffer can reset or deallocate.
        let ringPtr = Unmanaged.passUnretained(ringBuffer)
        let srcNode = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let rb = ringPtr.takeUnretainedValue()
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            if let buffer = abl.first, let ptr = buffer.mData?.assumingMemoryBound(to: Float.self) {
                rb.read(into: ptr, count: Int(frameCount))
            }
            return noErr
        }
        self.sourceNode = srcNode
        return srcNode
    }

    private func attachProcessingChain(
        in engine: AVAudioEngine,
        upstreamNode: AVAudioNode,
        audioUnit au: AVAudioUnit,
        monoFormat: AVAudioFormat,
        stereoFormat: AVAudioFormat,
        existingInputGain: (node: AVAudioUnitEffect, unit: InputGainAudioUnit)? = nil,
        inputGainDB: Float,
        inputMuted: Bool,
        outputGainDB: Float,
        inputMeterRingBuffer: AudioRingBuffer?,
        dspLoadMetrics: DSPLoadMetrics?
    ) {
        if let oldEngine = au.engine, oldEngine !== engine {
            oldEngine.detach(au)
        }
        if upstreamNode.engine !== engine {
            engine.attach(upstreamNode)
        }
        if au.engine !== engine {
            engine.attach(au)
        }

        let inGain = existingInputGain ?? InputGainAudioUnit.makeNode(
            initialGainDB: inputGainDB,
            isMuted: inputMuted,
            ringBuffer: inputMeterRingBuffer
        )
        if let inGain {
            self.inputGainNode = inGain.node
            self.inputGainUnit = inGain.unit
            engine.attach(inGain.node)
            engine.connect(upstreamNode, to: inGain.node, fromBus: 0, toBus: 0, format: monoFormat)
            engine.connect(inGain.node, to: au, fromBus: 0, toBus: 0, format: monoFormat)
        } else {
            engine.connect(upstreamNode, to: au, fromBus: 0, toBus: 0, format: monoFormat)
        }

        if let gain = RampedGainAudioUnit.makeNode(initialGainDB: outputGainDB, dspLoadMetrics: dspLoadMetrics) {
            self.gainNode = gain.node
            self.gainUnit = gain.unit
            engine.attach(gain.node)
            engine.connect(au, to: gain.node, fromBus: 0, toBus: 0, format: stereoFormat)
            engine.connect(gain.node, to: engine.mainMixerNode, fromBus: 0, toBus: 0, format: stereoFormat)
        } else {
            engine.connect(au, to: engine.mainMixerNode, fromBus: 0, toBus: 0, format: stereoFormat)
        }
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: stereoFormat)
    }

    private func installOutputMetricsTap(on engine: AVAudioEngine, ringBuffer: AudioRingBuffer) {
        let ringPtr = Unmanaged.passUnretained(ringBuffer)
        engine.mainMixerNode.removeTap(onBus: 0)
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
            let rb = ringPtr.takeUnretainedValue()
            let (rms, peak) = Self.calculateMetrics(buffer: buffer)
            rb.recordOutputMetrics(rms: rms, peak: peak)
        }
    }

    private func bindOutputDevice(
        on outputUnit: AudioUnit,
        deviceID: AudioDeviceID,
        totalOutputChannels: Int,
        subDeviceChannelCounts: [Int]?
    ) throws {
        var outDeviceID = deviceID
        let deviceSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        let devStatus = AudioUnitSetProperty(
            outputUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &outDeviceID,
            deviceSize
        )
        guard devStatus == noErr else {
            throw NSError(domain: "LiveAudioBackend", code: Int(devStatus), userInfo: [NSLocalizedDescriptionKey: "Failed to bind output device (\(devStatus))."])
        }
        applyOutputChannelMap(
            to: outputUnit,
            totalOutputChannels: totalOutputChannels,
            subDeviceChannelCounts: subDeviceChannelCounts,
            includeGlobalScope: false
        )
    }

    private func applyOutputChannelMap(
        to outputUnit: AudioUnit,
        totalOutputChannels: Int,
        subDeviceChannelCounts: [Int]?,
        includeGlobalScope: Bool
    ) {
        guard totalOutputChannels > 0 else { return }
        var channelMap = CoreAudioHelper.createOutputChannelMap(
            totalChannels: totalOutputChannels,
            subDeviceChannelCounts: subDeviceChannelCounts
        )
        let mapSize = UInt32(MemoryLayout<Int32>.size * channelMap.count)
        _ = AudioUnitSetProperty(outputUnit, kAudioOutputUnitProperty_ChannelMap, kAudioUnitScope_Output, 0, &channelMap, mapSize)
        if includeGlobalScope {
            _ = AudioUnitSetProperty(outputUnit, kAudioOutputUnitProperty_ChannelMap, kAudioUnitScope_Global, 0, &channelMap, mapSize)
        }
    }

    func setInputGain(gainDB: Float, isMuted: Bool) {
        guard let inputGainUnit else { return }
        inputGainUnit.setGain(db: gainDB, isMuted: isMuted)
    }

    func setOutputGainDB(_ gainDB: Float) {
        // Never touch `engine.mainMixerNode` when no audio graph is built; doing so on an empty
        // AVAudioEngine would implicitly initialize a mixer and bind to the output hardware.
        guard let gainUnit else { return }
        gainUnit.setGainDB(gainDB)
    }

    func stopAll() {
        inputCapturer?.stop()
        inputCapturer = nil
        if gainNode != nil || inputGainNode != nil || sourceNode != nil || inputSelectNode != nil {
            engine.mainMixerNode.removeTap(onBus: 0)
        }
        engine.stop()
        engine.reset()
        sourceNode = nil
        inputSelectNode = nil
        inputGainNode = nil
        inputGainUnit = nil
        gainNode = nil
        gainUnit = nil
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
}

/// Carries a value across a concurrency boundary that the compiler cannot verify.
private struct UncheckedSendable<Value>: @unchecked Sendable {
    let value: Value
}

/// Serializes all hardware, CoreAudio aggregate, and `AVAudioEngine` mutations onto `audioQueue`.
private final class AudioQueueWorker: @unchecked Sendable {
    let audioQueue = DispatchQueue(label: "pl.tepper.pluck.audioQueue", qos: .userInitiated)
    private let hardware: AudioHardwareProviding
    private let backend: AudioBackendControlling
    private let ringBuffer: AudioRingBuffer
    private let dspLoadMetrics: DSPLoadMetrics
    private let midiManager: MIDIManager
    private let logger = Logger(subsystem: "pl.tepper.Pluck", category: "AudioEngine")

    private var configVersion: Int = 0
    private var pluginLoadGeneration: Int = 0
    private var desiredRunning: Bool = false
    private var privateAggregateID: AudioDeviceID? = nil
    private var activeUnit: AVAudioUnit? = nil
    private var activePlugin: SupportedPlugin? = nil
    private var currentInputGainDB: Float = InputGain.unityDB
    private var currentInputMuted: Bool = false
    private var currentOutputGainDB: Float = OutputGain.unityDB
    private weak var owner: AudioEngineManager?

    init(
        owner: AudioEngineManager,
        hardware: AudioHardwareProviding,
        backend: AudioBackendControlling,
        ringBuffer: AudioRingBuffer,
        dspLoadMetrics: DSPLoadMetrics,
        midiManager: MIDIManager,
        initialInputGainDB: Float,
        initialInputMuted: Bool,
        initialOutputGainDB: Float
    ) {
        self.owner = owner
        self.hardware = hardware
        self.backend = backend
        self.ringBuffer = ringBuffer
        self.dspLoadMetrics = dspLoadMetrics
        self.midiManager = midiManager
        self.currentInputGainDB = initialInputGainDB
        self.currentInputMuted = initialInputMuted
        self.currentOutputGainDB = initialOutputGainDB
    }

    func activeEngineMatches(_ engineID: ObjectIdentifier?) -> Bool {
        guard let engineID = engineID else { return true }
        return engineID == backend.activeEngineID
    }

    func activatePassively(plugin: SupportedPlugin, loadGeneration: Int) {
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            self.hardware.destroyAllOrphanedAggregateDevices()
            self.pluginLoadGeneration = loadGeneration
            self.loadPluginIfNeeded(plugin, generation: loadGeneration, stoppedFromLive: false) { _ in }
        }
    }

    func setInputGain(gainDB: Float, isMuted: Bool) {
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            self.currentInputGainDB = gainDB
            self.currentInputMuted = isMuted
            self.backend.setInputGain(gainDB: gainDB, isMuted: isMuted)
        }
    }

    func setOutputGainDB(_ gainDB: Float) {
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            self.currentOutputGainDB = gainDB
            self.backend.setOutputGainDB(gainDB)
        }
    }

    func switchPlugin(to plugin: SupportedPlugin, loadGeneration: Int, stopVersion: Int, stoppedFromLive: Bool) {
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            self.configVersion = stopVersion
            self.desiredRunning = false
            self.pluginLoadGeneration = loadGeneration
            self.teardownHardware()
            self.activeUnit = nil
            self.activePlugin = nil
            self.loadPluginIfNeeded(plugin, generation: loadGeneration, stoppedFromLive: stoppedFromLive) { _ in }
        }
    }

    func start(version: Int, plugin: SupportedPlugin, loadGeneration: Int, snapshot: RoutingSnapshot) {
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            self.configVersion = version
            self.desiredRunning = true
            self.configureAndRun(version: version, plugin: plugin, loadGeneration: loadGeneration, snapshot: snapshot)
        }
    }

    func reconfigureIfRunning(version: Int, plugin: SupportedPlugin, loadGeneration: Int, snapshot: RoutingSnapshot) {
        audioQueue.async { [weak self] in
            guard let self = self, self.desiredRunning else { return }
            self.configVersion = version
            self.configureAndRun(version: version, plugin: plugin, loadGeneration: loadGeneration, snapshot: snapshot)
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

    func handleEngineConfigurationChanged(changedEngineID: ObjectIdentifier?) {
        guard activeEngineMatches(changedEngineID) else { return }
        let stoppedUnexpectedly = desiredRunning && !backend.isEngineRunning
        handleTopologyChanged(engineStoppedUnexpectedly: stoppedUnexpectedly)
    }

    func handleTopologyChanged(engineStoppedUnexpectedly: Bool = false) {
        let freshDevices = hardware.getAllDevices()
        let wasDesiredRunning = desiredRunning
        let owner = self.owner
        Task { @MainActor in
            owner?.applyTopologyChangeOnMain(
                freshDevices: freshDevices,
                wasDesiredRunning: wasDesiredRunning,
                engineStoppedUnexpectedly: engineStoppedUnexpectedly
            )
        }
    }

    private func teardownHardware() {
        midiManager.detachAudioUnitSink()
        backend.stopAll()
        if let aggID = privateAggregateID {
            hardware.destroyAggregateDevice(aggID)
            privateAggregateID = nil
        }
    }

    private func loadPluginIfNeeded(
        _ plugin: SupportedPlugin,
        generation: Int,
        stoppedFromLive: Bool,
        completion: @escaping @Sendable (AVAudioUnit?) -> Void
    ) {
        guard pluginLoadGeneration == generation else {
            completion(nil)
            return
        }

        if let existing = activeUnit, activePlugin == plugin {
            completion(existing)
            return
        }

        let desc = plugin.componentDescription

        guard backend.isComponentAvailable(desc) else {
            logger.warning("\(plugin.displayName, privacy: .public) Audio Unit not found on system.")
            let owner = self.owner
            let running = self.desiredRunning
            Task { @MainActor in
                owner?.handlePluginUnavailableOnMain(plugin: plugin, generation: generation, whileRunning: running)
            }
            completion(nil)
            return
        }

        backend.instantiateAudioUnit(desc) { [weak self] audioUnit, error in
            guard let self = self else { return }
            // Boxing is safe because AVAudioUnit is Sendable; SDKs before macOS 27 just do not declare it.
            let loaded = UncheckedSendable(value: audioUnit)
            self.audioQueue.async {
                guard self.pluginLoadGeneration == generation else {
                    completion(nil)
                    return
                }

                guard let au = loaded.value else {
                    let msg = error?.localizedDescription ?? "Unknown error"
                    self.logger.error("Failed to instantiate \(plugin.displayName, privacy: .public): \(msg, privacy: .public)")
                    let owner = self.owner
                    Task { @MainActor in
                        owner?.handlePluginLoadFailureOnMain(plugin: plugin, generation: generation, message: "Load failed (\(plugin.displayName)): \(msg)")
                    }
                    completion(nil)
                    return
                }

                self.activeUnit = au
                self.activePlugin = plugin
                self.backend.preparePassively(
                    audioUnit: au,
                    ringBuffer: self.ringBuffer,
                    inputGainDB: self.currentInputGainDB,
                    inputMuted: self.currentInputMuted,
                    outputGainDB: self.currentOutputGainDB
                )
                let owner = self.owner
                let unit = UncheckedSendable(value: au)
                Task { @MainActor in
                    owner?.handlePluginLoadedOnMain(plugin: plugin, unit: unit.value, generation: generation, stoppedFromLive: stoppedFromLive)
                    self.audioQueue.async {
                        completion(unit.value)
                    }
                }
            }
        }
    }

    private func configureAndRun(version: Int, plugin: SupportedPlugin, loadGeneration: Int, snapshot: RoutingSnapshot) {
        guard configVersion == version, desiredRunning else { return }

        teardownHardware()

        guard let input = snapshot.input, let output = snapshot.output else {
            let owner = self.owner
            Task { @MainActor in
                owner?.handleEngineStartFailureOnMain(version: version, message: "Input or output device not selected.")
            }
            return
        }

        if activeUnit == nil || activePlugin != plugin {
            if backend.isComponentAvailable(plugin.componentDescription) {
                pluginLoadGeneration = loadGeneration
                loadPluginIfNeeded(plugin, generation: loadGeneration, stoppedFromLive: false) { [weak self] au in
                    guard let self = self, au != nil else { return }
                    self.configureAndRun(version: version, plugin: plugin, loadGeneration: loadGeneration, snapshot: snapshot)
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

        if abs(captureSampleRate - targetSampleRate) > 1.0,
           hardware.setNominalSampleRate(deviceID: input.deviceID, sampleRate: targetSampleRate) {
            waitForInputSampleRateMatch(
                version: version,
                input: input,
                output: output,
                targetDeviceID: targetDeviceID,
                subChannelCounts: subChannelCounts,
                targetSampleRate: targetSampleRate,
                fallbackCaptureSampleRate: captureSampleRate,
                snapshot: snapshot,
                attemptsRemaining: 12
            )
            return
        }

        finishConfigureAndRun(
            version: version,
            input: input,
            output: output,
            targetDeviceID: targetDeviceID,
            subChannelCounts: subChannelCounts,
            targetSampleRate: targetSampleRate,
            captureSampleRate: captureSampleRate,
            snapshot: snapshot
        )
    }

    private func waitForInputSampleRateMatch(
        version: Int,
        input: AudioDevice,
        output: AudioDevice,
        targetDeviceID: AudioDeviceID,
        subChannelCounts: [Int]?,
        targetSampleRate: Float64,
        fallbackCaptureSampleRate: Float64,
        snapshot: RoutingSnapshot,
        attemptsRemaining: Int
    ) {
        guard configVersion == version, desiredRunning else {
            teardownHardware()
            return
        }
        let updated = hardware.getNominalSampleRate(deviceID: input.deviceID)
        if abs(updated - targetSampleRate) <= 1.0 {
            finishConfigureAndRun(
                version: version,
                input: input,
                output: output,
                targetDeviceID: targetDeviceID,
                subChannelCounts: subChannelCounts,
                targetSampleRate: targetSampleRate,
                captureSampleRate: updated,
                snapshot: snapshot
            )
            return
        }
        guard attemptsRemaining > 0 else {
            finishConfigureAndRun(
                version: version,
                input: input,
                output: output,
                targetDeviceID: targetDeviceID,
                subChannelCounts: subChannelCounts,
                targetSampleRate: targetSampleRate,
                captureSampleRate: fallbackCaptureSampleRate,
                snapshot: snapshot
            )
            return
        }
        audioQueue.asyncAfter(deadline: .now() + .milliseconds(25)) { [weak self] in
            self?.waitForInputSampleRateMatch(
                version: version,
                input: input,
                output: output,
                targetDeviceID: targetDeviceID,
                subChannelCounts: subChannelCounts,
                targetSampleRate: targetSampleRate,
                fallbackCaptureSampleRate: fallbackCaptureSampleRate,
                snapshot: snapshot,
                attemptsRemaining: attemptsRemaining - 1
            )
        }
    }

    private func finishConfigureAndRun(
        version: Int,
        input: AudioDevice,
        output: AudioDevice,
        targetDeviceID: AudioDeviceID,
        subChannelCounts: [Int]?,
        targetSampleRate: Float64,
        captureSampleRate: Float64,
        snapshot: RoutingSnapshot
    ) {
        guard configVersion == version, desiredRunning else {
            teardownHardware()
            return
        }

        let totalOutputChannels = hardware.getChannelCount(deviceID: targetDeviceID, isInput: false)

        let preferDirectMode = AudioTransportMode.canAttemptDirect(
            inputDeviceID: input.deviceID,
            targetOutputDeviceID: targetDeviceID,
            isMultiOutput: output.isMultiOutput,
            captureSampleRate: captureSampleRate,
            targetSampleRate: targetSampleRate
        )

        do {
            let transportMode = try backend.configureAndStart(
                audioUnit: activeUnit,
                inputDeviceID: input.deviceID,
                inputChannel: snapshot.inputChannel,
                captureSampleRate: captureSampleRate,
                targetOutputDeviceID: targetDeviceID,
                targetSampleRate: targetSampleRate,
                totalOutputChannels: totalOutputChannels,
                subDeviceChannelCounts: subChannelCounts,
                bufferSize: snapshot.bufferSize,
                ringBuffer: ringBuffer,
                dspLoadMetrics: dspLoadMetrics,
                inputGainDB: self.currentInputGainDB,
                inputMuted: self.currentInputMuted,
                outputGainDB: self.currentOutputGainDB,
                preferDirectMode: preferDirectMode,
                shouldStart: true
            )

            midiManager.attachAudioUnitSink(backend.midiScheduleBlock(for: activeUnit))

            let inLatency = hardware.getDeviceLatencyFrames(deviceID: input.deviceID, isInput: true)
            let outLatency = hardware.getDeviceLatencyFrames(deviceID: targetDeviceID, isInput: false)
            let effectiveOutBuf = hardware.getBufferSize(deviceID: targetDeviceID)
            let activeBuf = effectiveOutBuf > 0 ? effectiveOutBuf : snapshot.bufferSize
            let (totalLatencyMs, auLatencyMs) = AudioTransportMode.estimatedRoundTripLatencyMs(
                inputLatencyFrames: inLatency,
                outputLatencyFrames: outLatency,
                bufferSize: activeBuf,
                sampleRate: targetSampleRate,
                transportMode: transportMode,
                pluginLatencySeconds: activeUnit?.auAudioUnit.latency ?? 0.0
            )

            let owner = self.owner
            Task { @MainActor in
                owner?.handleEngineStartedOnMain(
                    version: version,
                    latencyMs: totalLatencyMs,
                    pluginLatencyMs: auLatencyMs,
                    transportMode: transportMode,
                    bufferSize: activeBuf,
                    sampleRate: targetSampleRate
                )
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

/// RAII wrapper ensuring `ProcessInfo.endActivity` always runs even if the owning manager
/// is deallocated without an explicit `stopEngine()` call.
private final class ActivityAssertion: @unchecked Sendable {
    private let lock = UnfairLock()
    private var token: NSObjectProtocol?

    init(reason: String) {
        self.token = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: reason
        )
    }

    func end() {
        let current = lock.withLock { () -> NSObjectProtocol? in
            let existing = token
            token = nil
            return existing
        }
        if let current {
            ProcessInfo.processInfo.endActivity(current)
        }
    }

    deinit {
        end()
    }
}

/// Token managing the lifetime of a block-based `NotificationCenter` observer.
/// Safe to release from any thread.
final class NotificationObserverToken: @unchecked Sendable {
    private let observer: NSObjectProtocol

    init(_ observer: NSObjectProtocol) {
        self.observer = observer
    }

    deinit {
        NotificationCenter.default.removeObserver(observer)
    }
}

/// Manages audio hardware routing, Line 6 Helix Native / Helix Stadium Native AU hosting, preset persistence, and metering.
@MainActor
public final class AudioEngineManager: ObservableObject {
    public let meterModel = AudioMeterModel()
    public let cpuMeterModel = CPUMeterModel()
    public let inputGainModel: InputGainModel
    public let outputGainModel: OutputGainModel
    public let midiManager: MIDIManager

    @Published public private(set) var engineState: EngineState = .idle
    @Published public private(set) var activeUnit: AVAudioUnit? = nil
    @Published public private(set) var availablePlugins: [SupportedPlugin] = []
    @Published public private(set) var selectedPlugin: SupportedPlugin = .helixNative
    @Published public private(set) var loadedPlugin: SupportedPlugin? = nil

    /// The plugin whose code this process has loaded. Plugins load in-process and Helix Native
    /// and Helix Stadium Native define the same Objective-C classes, which can't be unloaded,
    /// so a process must never load the other one.
    public private(set) var pluginLoadedInProcess: SupportedPlugin? = nil

    /// Called instead of switching in place when the requested plugin differs from the one this
    /// process has loaded. The new selection and the current plugin's state are saved first;
    /// the handler relaunches Pluck (returning `true` on success), which then loads the new plugin.
    /// If it returns `false`, Pluck rolls back the saved selection and surfaces an error.
    /// When nil, switching happens in place.
    public var relaunchHandler: (@MainActor () -> Bool)? = nil
    @Published public private(set) var availableDevices: [AudioDevice] = []
    @Published public private(set) var disconnectedInputDevice: DisconnectedAudioDevice? = nil
    @Published public private(set) var disconnectedOutputDevice: DisconnectedAudioDevice? = nil
    @Published public private(set) var micPermissionDenied: Bool = false
    @Published public private(set) var estimatedRoundTripLatencyMs: Double? = nil
    @Published public private(set) var pluginLatencyMs: Double? = nil
    @Published public private(set) var activeTransportMode: AudioTransportMode? = nil
    @Published public private(set) var activeSampleRate: Double? = nil

    public var isRunning: Bool { engineState == .running }
    public var isBusy: Bool { engineState.isLoadingPlugin || engineState == .starting }
    public var statusMessage: String { engineState.statusText }
    public var hasAnySupportedPlugin: Bool { !availablePlugins.isEmpty }
    public var canSwitchPlugins: Bool { availablePlugins.count > 1 }
    public var windowTitle: String {
        if canSwitchPlugins || !hasAnySupportedPlugin {
            return "Pluck"
        }
        return "Pluck — \(selectedPlugin.displayName)"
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
            cancelPendingLaunchAutoStart()
            clearReconnectWait(forInput: true)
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
            cancelPendingLaunchAutoStart()
            clearReconnectWait(forInput: false)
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
            scheduleReconfigurationIfNeeded()
        }
    }

    @Published public var isBypassed: Bool = false {
        didSet {
            guard isInitialized, !isSuppressingDidSet else { return }
            userDefaults.set(isBypassed, forKey: Keys.isBypassed)
            logger.info("Bypass toggled: \(self.isBypassed)")
            activeUnit?.auAudioUnit.shouldBypassEffect = isBypassed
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
    private let stateDirectoryURL: URL?
    private let logger = Logger(subsystem: "pl.tepper.Pluck", category: "AudioEngine")

    private let ringBuffer = AudioRingBuffer(capacity: 16384)
    private let dspLoadMetrics = DSPLoadMetrics()
    private lazy var worker: AudioQueueWorker = {
        AudioQueueWorker(
            owner: self,
            hardware: hardware,
            backend: backendInstance,
            ringBuffer: ringBuffer,
            dspLoadMetrics: dspLoadMetrics,
            midiManager: midiManager,
            initialInputGainDB: inputGainModel.gainDB,
            initialInputMuted: inputGainModel.isMuted,
            initialOutputGainDB: outputGainModel.gainDB
        )
    }()
    private let backendInstance: AudioBackendControlling
    private let microphonePermission: MicrophonePermissionProviding

    /// Test hook called after each engine-start callback from the worker, including stale ones.
    var engineStartCallbackObserver: (() -> Void)?

    private let expectedLaunchInputUID: String?
    private let expectedLaunchOutputUID: String?
    private let savedLaunchInputChannel: Int?
    private var pendingLaunchAutoStart: Bool = false
    private var launchedFromPluginSwitch: Bool = false
    private var shouldResumeEngineOnReconnect: Bool = false
    private var isAutoReconnectStartInFlight: Bool = false
    private var reconnectRetriesRemaining: Int = 0
    private var pendingReconnectStartWorkItem: DispatchWorkItem?
    private let reconnectSettleDelay: TimeInterval
    private let reconnectRetryDelay: TimeInterval
    private var isInitialized = false
    private var isActivated = false
    private var isSuppressingDidSet = false
    private var latestPublishedVersion: Int = 0
    private var pluginLoadGeneration: Int = 0
    private var failedFallbackPlugins: Set<SupportedPlugin> = []
    private var allowFallbackOnLoadFailure = false
    private var pendingReconfigWorkItem: DispatchWorkItem?
    private var meterTimer: Timer?
    private var activityAssertion: ActivityAssertion? = nil
    private var didTerminateStop = false
    private var deviceListenerToken: DeviceListenerToken?
    private var engineConfigObserver: NotificationObserverToken?

    public convenience init(autoActivate: Bool = false) {
        self.init(
            hardware: SystemAudioHardware(),
            backend: nil,
            midiHardware: SystemMIDIHardware(),
            userDefaults: .standard,
            fileManager: .default,
            stateDirectoryURL: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
                .appendingPathComponent("Pluck", isDirectory: true),
            autoActivate: autoActivate
        )
    }

    /// Presets are kept in `stateDirectoryURL`, or not kept when it is nil; only the public initializer passes the real directory.
    init(
        hardware: AudioHardwareProviding,
        backend: AudioBackendControlling?,
        microphonePermission: MicrophonePermissionProviding = SystemMicrophonePermission(),
        midiHardware: MIDIHardwareProviding = NoOpMIDIHardware(),
        userDefaults: UserDefaults = .standard,
        fileManager: FileManager = .default,
        stateDirectoryURL: URL?,
        reconnectSettleDelay: TimeInterval = 0.35,
        reconnectRetryDelay: TimeInterval = 1.0,
        autoActivate: Bool = false
    ) {
        self.hardware = hardware
        self.backendInstance = backend ?? LiveAudioBackend()
        self.microphonePermission = microphonePermission
        self.inputGainModel = InputGainModel(userDefaults: userDefaults)
        self.outputGainModel = OutputGainModel(userDefaults: userDefaults)
        self.midiManager = MIDIManager(hardware: midiHardware, userDefaults: userDefaults)
        self.userDefaults = userDefaults
        self.fileManager = fileManager
        self.stateDirectoryURL = stateDirectoryURL
        self.reconnectSettleDelay = reconnectSettleDelay
        self.reconnectRetryDelay = reconnectRetryDelay

        let devices = hardware.getAllDevices()
        self.availableDevices = devices

        let savedInUID = userDefaults.string(forKey: Keys.selectedInputUID)
        let savedOutUID = userDefaults.string(forKey: Keys.selectedOutputUID)
        let savedChannel = userDefaults.object(forKey: Keys.selectedInputChannel) as? Int
        let savedBufferSize = userDefaults.object(forKey: Keys.selectedBufferSize) as? Int
        let savedBypass = userDefaults.object(forKey: Keys.isBypassed) as? Bool

        self.expectedLaunchInputUID = (savedInUID?.isEmpty == false) ? savedInUID : nil
        self.expectedLaunchOutputUID = (savedOutUID?.isEmpty == false) ? savedOutUID : nil
        self.savedLaunchInputChannel = savedChannel

        let suppressedForSwitch = userDefaults.bool(forKey: StartupPreferenceKeys.suppressAutoStartOnNextLaunch)
        if suppressedForSwitch {
            userDefaults.set(false, forKey: StartupPreferenceKeys.suppressAutoStartOnNextLaunch)
        }
        let stoppedFromLiveSwitch = userDefaults.bool(forKey: StartupPreferenceKeys.stoppedFromLiveOnPluginSwitch)
        if stoppedFromLiveSwitch {
            userDefaults.set(false, forKey: StartupPreferenceKeys.stoppedFromLiveOnPluginSwitch)
        }
        self.launchedFromPluginSwitch = stoppedFromLiveSwitch
        self.pendingLaunchAutoStart = userDefaults.bool(forKey: StartupPreferenceKeys.autoStartEngine) && !suppressedForSwitch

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
            self.selectedBufferSize = UInt32(clamping: min(max(32, buf), 4096))
        }
        if let bypass = savedBypass {
            self.isBypassed = bypass
        }

        self.ringBuffer.setTargetBufferSize(self.selectedBufferSize)

        let installedPlugins = Self.detectAvailablePlugins(using: self.backendInstance)
        self.availablePlugins = installedPlugins
        let savedPluginRaw = userDefaults.string(forKey: Keys.selectedPlugin)
        let hasLegacyPreset = self.legacyHelixPresetExists()
        if let initialPlugin = SupportedPlugin.resolveInitialPlugin(
            available: installedPlugins,
            savedRawValue: savedPluginRaw,
            hasLegacyHelixPreset: hasLegacyPreset
        ) {
            self.selectedPlugin = initialPlugin
        }

        self.isInitialized = true
        self.inputGainModel.onEffectiveGainChanged = { [weak self] gainDB, isMuted in
            self?.worker.setInputGain(gainDB: gainDB, isMuted: isMuted)
        }
        self.outputGainModel.onGainChanged = { [weak self] gainDB in
            self?.worker.setOutputGainDB(gainDB)
        }

        if autoActivate {
            activate()
        }
    }

    /// Persists the currently active input/output device UIDs if none are saved yet.
    public func persistCurrentDeviceSelectionsIfNeeded() {
        if let input = selectedInputDevice, userDefaults.string(forKey: Keys.selectedInputUID) == nil {
            userDefaults.set(input.uid, forKey: Keys.selectedInputUID)
        }
        if let output = selectedOutputDevice, userDefaults.string(forKey: Keys.selectedOutputUID) == nil {
            userDefaults.set(output.uid, forKey: Keys.selectedOutputUID)
        }
    }

    /// Cancels any active disconnect-reconnect wait when the user disables Auto-Reconnect Audio.
    public func handleAutoReconnectSettingChanged(enabled: Bool) {
        if !enabled {
            cancelPendingReconnect(restoreState: true)
        }
    }

    // MARK: - Persistence

    private func legacyHelixPresetExists() -> Bool {
        guard let dir = stateDirectoryURL,
              let legacyName = SupportedPlugin.helixNative.legacyStateFilename else {
            return false
        }
        return fileManager.fileExists(atPath: dir.appendingPathComponent(legacyName).path)
    }

    public func pluginStateURL(for plugin: SupportedPlugin) -> URL? {
        guard let baseDir = stateDirectoryURL else { return nil }
        if !fileManager.fileExists(atPath: baseDir.path) {
            try? fileManager.createDirectory(at: baseDir, withIntermediateDirectories: true)
        }
        return baseDir.appendingPathComponent(plugin.stateFilename)
    }

    public func savePluginState() {
        guard let plugin = loadedPlugin,
              let au = activeUnit?.auAudioUnit,
              let state = au.fullState,
              let url = pluginStateURL(for: plugin) else { return }
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0)
            try data.write(to: url, options: .atomic)
            logger.info("Saved \(plugin.displayName, privacy: .public) state to \(url.path, privacy: .public)")
        } catch {
            logger.error("Failed to save \(plugin.displayName, privacy: .public) state: \(error.localizedDescription, privacy: .public)")
        }
    }

    public func restorePluginState(to unit: AVAudioUnit, for plugin: SupportedPlugin) {
        let candidateURLs: [URL] = {
            var urls: [URL] = []
            if let primary = pluginStateURL(for: plugin) {
                urls.append(primary)
            }
            if let dir = stateDirectoryURL, let legacyName = plugin.legacyStateFilename {
                urls.append(dir.appendingPathComponent(legacyName))
            }
            return urls
        }()

        if let existingURL = candidateURLs.first(where: { fileManager.fileExists(atPath: $0.path) }) {
            do {
                let data = try Data(contentsOf: existingURL)
                if let state = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
                    unit.auAudioUnit.fullState = state
                    logger.info("Restored \(plugin.displayName, privacy: .public) state from \(existingURL.path, privacy: .public)")
                }
            } catch {
                logger.error("Failed to restore \(plugin.displayName, privacy: .public) state: \(error.localizedDescription, privacy: .public)")
            }
        }
        unit.auAudioUnit.shouldBypassEffect = isBypassed
    }

    // MARK: - Plugin Selection & Discovery

    private static func detectAvailablePlugins(using backend: AudioBackendControlling) -> [SupportedPlugin] {
        SupportedPlugin.allCases.filter { backend.isComponentAvailable($0.componentDescription) }
    }

    /// Switches to the requested Line 6 plugin, saving and unloading the current AU safely.
    /// If the engine is currently running, it stops first so the user can resume deliberately.
    public func selectPlugin(_ plugin: SupportedPlugin) {
        failedFallbackPlugins = []
        performPluginSelection(plugin, allowFallback: false)
    }

    private func performPluginSelection(_ plugin: SupportedPlugin, allowFallback: Bool) {
        guard availablePlugins.contains(plugin) else { return }
        if plugin == selectedPlugin && activeUnit != nil && !engineState.isError {
            return
        }

        let wasRunningOrStarting = isRunning || engineState == .starting
        pendingLaunchAutoStart = false
        cancelPendingReconnect(restoreState: false)
        pendingReconfigWorkItem?.cancel()
        pendingReconfigWorkItem = nil

        // Persist the currently loaded unit's state BEFORE mutating selection or tearing down.
        savePluginState()

        if let loaded = pluginLoadedInProcess, loaded != plugin, let relaunch = relaunchHandler {
            let previousSelectedPlugin = selectedPlugin
            let previousSavedPlugin = userDefaults.object(forKey: Keys.selectedPlugin)
            let previousSuppressAutoStart = userDefaults.object(forKey: StartupPreferenceKeys.suppressAutoStartOnNextLaunch)
            let previousStoppedFromLive = userDefaults.object(forKey: StartupPreferenceKeys.stoppedFromLiveOnPluginSwitch)
            let previousSkipDonation = userDefaults.object(forKey: DonationPromptKeys.skipLaunchCountOnNextLaunch)

            selectedPlugin = plugin
            userDefaults.set(plugin.rawValue, forKey: Keys.selectedPlugin)
            userDefaults.set(true, forKey: StartupPreferenceKeys.suppressAutoStartOnNextLaunch)
            userDefaults.set(wasRunningOrStarting, forKey: StartupPreferenceKeys.stoppedFromLiveOnPluginSwitch)
            DonationPromptController.markInternalRelaunch(in: userDefaults)
            logger.info("Relaunching to switch from \(loaded.displayName, privacy: .public) to \(plugin.displayName, privacy: .public)")

            if !relaunch() {
                isSuppressingDidSet = true
                selectedPlugin = previousSelectedPlugin
                isSuppressingDidSet = false
                userDefaults.set(previousSavedPlugin, forKey: Keys.selectedPlugin)
                userDefaults.set(previousSuppressAutoStart, forKey: StartupPreferenceKeys.suppressAutoStartOnNextLaunch)
                userDefaults.set(previousStoppedFromLive, forKey: StartupPreferenceKeys.stoppedFromLiveOnPluginSwitch)
                userDefaults.set(previousSkipDonation, forKey: DonationPromptKeys.skipLaunchCountOnNextLaunch)
                engineState = .error("Could not relaunch Pluck to switch to \(plugin.displayName).")
            }
            return
        }

        resetLiveTelemetryOnMain()

        allowFallbackOnLoadFailure = allowFallback
        selectedPlugin = plugin
        userDefaults.set(plugin.rawValue, forKey: Keys.selectedPlugin)

        latestPublishedVersion += 1
        let stopVersion = latestPublishedVersion
        pluginLoadGeneration += 1
        let generation = pluginLoadGeneration

        // Tear down AUv2 Cocoa view synchronously on MainActor before releasing the AVAudioUnit on audioQueue.
        activeUnit = nil
        loadedPlugin = nil
        engineState = .loadingPlugin(plugin)

        let currentWorker = worker
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.pluginLoadGeneration == generation else { return }
            currentWorker.switchPlugin(
                to: plugin,
                loadGeneration: generation,
                stopVersion: stopVersion,
                stoppedFromLive: wasRunningOrStarting
            )
        }
    }

    /// Re-attempts loading the currently selected plugin (e.g. after a load failure).
    public func retryLoadingPlugin() {
        failedFallbackPlugins = []
        rescanPlugins()
        guard availablePlugins.contains(selectedPlugin),
              !engineState.isLoadingPlugin else { return }
        performPluginSelection(selectedPlugin, allowFallback: true)
    }

    /// Rescans installed supported plugins and loads or switches if the active plugin is missing.
    public func rescanPlugins() {
        let hadNoPlugins = availablePlugins.isEmpty
        let detected = Self.detectAvailablePlugins(using: backendInstance)
        availablePlugins = detected

        guard !detected.isEmpty else {
            activeUnit = nil
            loadedPlugin = nil
            engineState = .error("No supported Line 6 plugin installed.")
            return
        }

        let selectedMissing = !detected.contains(selectedPlugin)
        if hadNoPlugins || selectedMissing,
           let fallback = SupportedPlugin.resolveInitialPlugin(
               available: detected,
               savedRawValue: userDefaults.string(forKey: Keys.selectedPlugin),
               hasLegacyHelixPreset: legacyHelixPresetExists()
           ) {
            if isActivated && (selectedMissing || activeUnit == nil) {
                failedFallbackPlugins = []
                performPluginSelection(fallback, allowFallback: true)
                return
            }
            selectedPlugin = fallback
        }

        if isActivated && activeUnit == nil && !engineState.isLoadingPlugin {
            failedFallbackPlugins = []
            performPluginSelection(selectedPlugin, allowFallback: true)
        }
    }

    // MARK: - Lifecycle

    /// Passively activates device listeners and loads the active Line 6 AU editor without mutating hardware settings.
    public func activate() {
        guard !isActivated else { return }
        isActivated = true
        didTerminateStop = false
        logger.info("Activating AudioEngineManager...")
        midiManager.activate()

        let authStatus = microphonePermission.authorizationStatus()
        if authStatus == .denied || authStatus == .restricted {
            micPermissionDenied = true
        }

        let currentWorker = worker
        deviceListenerToken = hardware.addDevicesListener(queue: currentWorker.audioQueue) {
            currentWorker.handleTopologyChanged()
        }

        engineConfigObserver = NotificationObserverToken(NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: nil,
            queue: nil
        ) { notification in
            let changedEngineID = notification.object.map { ObjectIdentifier($0 as AnyObject) }
            currentWorker.audioQueue.async {
                currentWorker.handleEngineConfigurationChanged(changedEngineID: changedEngineID)
            }
        })

        let detected = Self.detectAvailablePlugins(using: backendInstance)
        availablePlugins = detected

        guard !detected.isEmpty else {
            engineState = .error("No supported Line 6 plugin installed.")
            return
        }

        if !detected.contains(selectedPlugin),
           let fallback = SupportedPlugin.resolveInitialPlugin(
               available: detected,
               savedRawValue: userDefaults.string(forKey: Keys.selectedPlugin),
               hasLegacyHelixPreset: legacyHelixPresetExists()
           ) {
            selectedPlugin = fallback
        }

        failedFallbackPlugins = []
        allowFallbackOnLoadFailure = true
        pluginLoadGeneration += 1
        let generation = pluginLoadGeneration
        let targetPlugin = selectedPlugin
        engineState = .loadingPlugin(targetPlugin)
        currentWorker.activatePassively(plugin: targetPlugin, loadGeneration: generation)
    }

    public func checkAndRequestMicrophoneAccess(completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        switch microphonePermission.authorizationStatus() {
        case .authorized:
            micPermissionDenied = false
            completion(true)
        case .notDetermined:
            microphonePermission.requestAccess { granted in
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
        startEngineInternal(isAutoReconnect: false)
    }

    private func startEngineInternal(isAutoReconnect: Bool) {
        guard !isRunning, !engineState.isLoadingPlugin, engineState != .starting else { return }
        cancelPendingLaunchAutoStart()
        if !isAutoReconnect {
            cancelPendingReconnect(restoreState: false)
        }
        didTerminateStop = false
        activate()

        checkAndRequestMicrophoneAccess { [weak self] granted in
            guard let self = self, granted else { return }
            self.pendingReconfigWorkItem?.cancel()
            self.pendingReconfigWorkItem = nil

            let snapshot = self.currentSnapshot()
            self.latestPublishedVersion += 1
            let version = self.latestPublishedVersion
            let plugin = self.selectedPlugin
            let generation = self.pluginLoadGeneration
            self.logger.info("Starting audio engine (version \(version), plugin \(plugin.displayName, privacy: .public))...")
            self.engineState = .starting
            self.worker.start(version: version, plugin: plugin, loadGeneration: generation, snapshot: snapshot)
        }
    }

    public func stopEngine() {
        cancelPendingLaunchAutoStart()
        cancelPendingReconnect(restoreState: true)
        pendingReconfigWorkItem?.cancel()
        pendingReconfigWorkItem = nil
        inputGainModel.cancelCalibration()
        savePluginState()

        latestPublishedVersion += 1
        let version = latestPublishedVersion

        resetLiveTelemetryOnMain()
        if let loaded = loadedPlugin, activeUnit != nil {
            engineState = .ready(loaded, stoppedForSwitch: false)
        } else if !engineState.isLoadingPlugin {
            engineState = .idle
        }

        worker.stop(version: version)
    }

    /// Synchronously stops audio hardware and cleans up private aggregates before app termination.
    public func stopEngineSynchronouslyForTermination() {
        guard !didTerminateStop else { return }
        didTerminateStop = true
        pendingReconnectStartWorkItem?.cancel()
        pendingReconnectStartWorkItem = nil
        pendingReconfigWorkItem?.cancel()
        pendingReconfigWorkItem = nil
        inputGainModel.cancelCalibration()
        inputGainModel.persistCurrentGain()
        outputGainModel.persistCurrentGain()
        savePluginState()
        stopMeterTimer()
        endActivityAssertion()
        worker.stopSynchronously()
        midiManager.stop()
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
        let pluginLatencyText = pluginLatencyMs.map { String(format: "%.2f ms", $0) } ?? "N/A"
        let installedNames = availablePlugins.isEmpty
            ? "None"
            : availablePlugins.map(\.displayName).joined(separator: ", ")
        let activePluginName = hasAnySupportedPlugin ? selectedPlugin.displayName : "None"
        return """
        Pluck Diagnostics
        - App Version: \(appVersion) (\(buildNumber))
        - macOS: \(osVersion)
        - Engine State: \(engineState.statusText)
        - Active Plugin: \(activePluginName)
        - Installed Plugins: \(installedNames)
        - Input Device: \(selectedInputDevice?.name ?? "None") [\(selectedInputDevice?.uid ?? "-")] (Ch \(selectedInputChannel + 1), \(Int(selectedInputDevice?.sampleRate ?? 0)) Hz)
        - Output Device: \(selectedOutputDevice?.name ?? "None") [\(selectedOutputDevice?.uid ?? "-")] (\(Int(selectedOutputDevice?.sampleRate ?? 0)) Hz, multiOut=\(selectedOutputDevice?.isMultiOutput ?? false))
        - Buffer Size: \(selectedBufferSize) samples
        - Audio Path: \(activeTransportMode?.diagnosticsText ?? "Inactive")
        - Est. Round-Trip Latency: \(latencyText) (Plugin: \(pluginLatencyText))\(activeSampleRate.map { String(format: "\n        - Active Sample Rate: %d Hz", Int($0.rounded())) } ?? "")
        - Audio DSP Load: \(cpuMeterModel.diagnosticsSummary)
        - Input Gain: \(InputGain.formattedDB(inputGainModel.gainDB))\(inputGainModel.isMuted ? " (Muted)" : "")
        - Output Gain: \(OutputGain.formattedDB(outputGainModel.gainDB))
        - Bypassed: \(isBypassed)
        - Startup: Full Screen=\(userDefaults.bool(forKey: StartupPreferenceKeys.openInFullScreen)), Auto-Start Engine=\(userDefaults.bool(forKey: StartupPreferenceKeys.autoStartEngine)), Auto-Reconnect Audio=\(StartupPreferenceKeys.isAutoReconnectEnabled(in: userDefaults))
        \(midiManager.buildDiagnosticsSection())
        """
    }

    // MARK: - Worker Callbacks (@MainActor)

    fileprivate func handlePluginUnavailableOnMain(plugin: SupportedPlugin, generation: Int, whileRunning: Bool) {
        guard pluginLoadGeneration == generation else { return }
        let detected = Self.detectAvailablePlugins(using: backendInstance)
        availablePlugins = detected

        guard !detected.isEmpty else {
            activeUnit = nil
            loadedPlugin = nil
            engineState = .error("No supported Line 6 plugin installed.")
            return
        }

        failedFallbackPlugins.insert(plugin)
        if let fallback = nextFallbackPlugin(excluding: failedFallbackPlugins, from: detected) {
            logger.warning("\(plugin.displayName, privacy: .public) is not available; falling back to \(fallback.displayName, privacy: .public).")
            performPluginSelection(fallback, allowFallback: true)
            return
        }

        if !whileRunning || engineState == .starting {
            engineState = .error("\(plugin.displayName) is not installed.")
        }
    }

    fileprivate func handlePluginLoadFailureOnMain(plugin: SupportedPlugin, generation: Int, message: String) {
        guard pluginLoadGeneration == generation else { return }
        let detected = Self.detectAvailablePlugins(using: backendInstance)
        availablePlugins = detected
        activeUnit = nil
        loadedPlugin = nil

        failedFallbackPlugins.insert(plugin)
        if allowFallbackOnLoadFailure,
           let fallback = nextFallbackPlugin(excluding: failedFallbackPlugins, from: detected) {
            logger.warning("Failed to load \(plugin.displayName, privacy: .public); falling back to \(fallback.displayName, privacy: .public).")
            performPluginSelection(fallback, allowFallback: true)
            return
        }

        if detected.isEmpty {
            engineState = .error("No supported Line 6 plugin installed.")
        } else {
            engineState = .error(message)
        }
    }

    fileprivate func handlePluginLoadedOnMain(
        plugin: SupportedPlugin,
        unit: AVAudioUnit,
        generation: Int,
        stoppedFromLive: Bool
    ) {
        guard pluginLoadGeneration == generation else { return }
        failedFallbackPlugins = []
        allowFallbackOnLoadFailure = false
        if pluginLoadedInProcess == nil {
            pluginLoadedInProcess = plugin
        }
        restorePluginState(to: unit, for: plugin)
        loadedPlugin = plugin
        activeUnit = unit
        if case .loadingPlugin = engineState {
            engineState = .ready(plugin, stoppedForSwitch: stoppedFromLive || launchedFromPluginSwitch)
        }
        launchedFromPluginSwitch = false
        attemptLaunchAutoStartIfNeeded()
    }

    private func nextFallbackPlugin(
        excluding excluded: Set<SupportedPlugin>,
        from detected: [SupportedPlugin]
    ) -> SupportedPlugin? {
        let candidates = detected.filter { !excluded.contains($0) }
        return SupportedPlugin.resolveInitialPlugin(
            available: candidates,
            savedRawValue: nil,
            hasLegacyHelixPreset: legacyHelixPresetExists()
        )
    }

    fileprivate func handleEngineStartedOnMain(
        version: Int,
        latencyMs: Double,
        pluginLatencyMs: Double,
        transportMode: AudioTransportMode,
        bufferSize: UInt32,
        sampleRate: Double
    ) {
        defer { engineStartCallbackObserver?() }
        guard latestPublishedVersion == version else { return }
        shouldResumeEngineOnReconnect = false
        isAutoReconnectStartInFlight = false
        reconnectRetriesRemaining = 0
        logger.info("Audio engine active (\(transportMode.diagnosticsText, privacy: .public), est. latency \(latencyMs, format: .fixed(precision: 1)) ms, plugin \(pluginLatencyMs, format: .fixed(precision: 1)) ms, \(Int(sampleRate.rounded())) Hz).")
        estimatedRoundTripLatencyMs = latencyMs
        self.pluginLatencyMs = pluginLatencyMs
        activeTransportMode = transportMode
        activeSampleRate = sampleRate
        cpuMeterModel.startSession(bufferSize: bufferSize, sampleRate: sampleRate)
        beginActivityAssertion()
        startMeterTimer()
        engineState = .running
    }

    fileprivate func handleEngineStartFailureOnMain(version: Int, message: String) {
        guard latestPublishedVersion == version else { return }
        estimatedRoundTripLatencyMs = nil
        pluginLatencyMs = nil
        activeTransportMode = nil
        activeSampleRate = nil
        if isAutoReconnectStartInFlight && reconnectRetriesRemaining > 0 && disconnectedInputDevice == nil && disconnectedOutputDevice == nil {
            reconnectRetriesRemaining -= 1
            shouldResumeEngineOnReconnect = true
            isAutoReconnectStartInFlight = false
            let retryLabel: String = {
                switch (selectedInputDevice?.name, selectedOutputDevice?.name) {
                case (let inName?, let outName?):
                    return inName == outName ? inName : "\(inName) and \(outName)"
                case (let inName?, nil):
                    return inName
                case (nil, let outName?):
                    return outName
                case (nil, nil):
                    return "audio device"
                }
            }()
            engineState = .waitingForReconnect(retryLabel)
            logger.warning("Auto-reconnect start failed (\(message, privacy: .public)); retrying in \(self.reconnectRetryDelay, format: .fixed(precision: 2))s.")
            scheduleReconnectEngineStart(retriesRemaining: reconnectRetriesRemaining, delay: reconnectRetryDelay)
            return
        }
        shouldResumeEngineOnReconnect = false
        isAutoReconnectStartInFlight = false
        reconnectRetriesRemaining = 0
        engineState = .error(message)
    }

    fileprivate func applyClampedBufferSizeOnMain(_ actual: UInt32) {
        isSuppressingDidSet = true
        selectedBufferSize = actual
        userDefaults.set(Int(actual), forKey: Keys.selectedBufferSize)
        isSuppressingDidSet = false
    }

    fileprivate func applyTopologyChangeOnMain(
        freshDevices: [AudioDevice],
        wasDesiredRunning: Bool,
        engineStoppedUnexpectedly: Bool = false
    ) {
        availableDevices = freshDevices

        let currentIn = selectedInputDevice
        let currentOut = selectedOutputDevice

        var missingName: String? = nil
        var updatedIn = currentIn
        var updatedOut = currentOut
        var restoredInputChannel: Int? = nil

        if pendingLaunchAutoStart && !wasDesiredRunning {
            if let expectedIn = expectedLaunchInputUID,
               let match = freshDevices.first(where: { $0.uid == expectedIn && $0.inputChannels > 0 }) {
                updatedIn = match
                if match.uid != currentIn?.uid, let savedCh = savedLaunchInputChannel {
                    restoredInputChannel = min(max(0, savedCh), match.inputChannels - 1)
                }
            } else if let curIn = currentIn {
                updatedIn = freshDevices.first(where: { $0.uid == curIn.uid })
                    ?? freshDevices.first(where: { $0.inputChannels > 0 })
            } else {
                updatedIn = freshDevices.first(where: { $0.inputChannels > 0 })
            }

            if let expectedOut = expectedLaunchOutputUID,
               let match = freshDevices.first(where: { $0.uid == expectedOut && $0.outputChannels > 0 }) {
                updatedOut = match
            } else if let curOut = currentOut {
                updatedOut = freshDevices.first(where: { $0.uid == curOut.uid })
                    ?? freshDevices.first(where: { $0.outputChannels > 0 })
            } else {
                updatedOut = freshDevices.first(where: { $0.outputChannels > 0 })
            }

            isSuppressingDidSet = true
            selectedInputDevice = updatedIn
            selectedOutputDevice = updatedOut
            if let restoredInputChannel {
                selectedInputChannel = restoredInputChannel
            } else if let dev = updatedIn, selectedInputChannel >= dev.inputChannels {
                selectedInputChannel = max(0, dev.inputChannels - 1)
            }
            isSuppressingDidSet = false

            attemptLaunchAutoStartIfNeeded()
            return
        }

        let autoReconnectEnabled = StartupPreferenceKeys.isAutoReconnectEnabled(in: userDefaults)
        if !autoReconnectEnabled {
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
                resetLiveTelemetryOnMain()
                engineState = .error("Audio device '\(disconnected)' disconnected. Engine stopped.")
                worker.stop(version: version)
            } else if wasDesiredRunning && engineStoppedUnexpectedly {
                logger.warning("Audio engine stopped unexpectedly after configuration change; reconfiguring.")
                scheduleReconfigurationIfNeeded()
            }
            return
        }

        var newDisconnectedIn = disconnectedInputDevice
        var newDisconnectedOut = disconnectedOutputDevice
        var reconnectedAnyDevice = false

        if let discIn = disconnectedInputDevice {
            if let match = Self.matchReconnectedDevice(for: discIn, in: freshDevices, isInput: true) {
                updatedIn = match
                newDisconnectedIn = nil
                reconnectedAnyDevice = true
                if let savedCh = discIn.inputChannel {
                    restoredInputChannel = min(max(0, savedCh), match.inputChannels - 1)
                }
                if match.uid != discIn.uid {
                    userDefaults.set(match.uid, forKey: Keys.selectedInputUID)
                }
            } else {
                updatedIn = nil
            }
        } else if let curIn = currentIn {
            if let match = freshDevices.first(where: { $0.uid == curIn.uid && $0.inputChannels > 0 }) {
                updatedIn = match
            } else {
                newDisconnectedIn = DisconnectedAudioDevice(uid: curIn.uid, name: curIn.name, inputChannel: selectedInputChannel)
                updatedIn = nil
                missingName = curIn.name
            }
        }

        if let discOut = disconnectedOutputDevice {
            if let match = Self.matchReconnectedDevice(for: discOut, in: freshDevices, isInput: false) {
                updatedOut = match
                newDisconnectedOut = nil
                reconnectedAnyDevice = true
                if match.uid != discOut.uid {
                    userDefaults.set(match.uid, forKey: Keys.selectedOutputUID)
                }
            } else {
                updatedOut = nil
            }
        } else if let curOut = currentOut {
            if let match = freshDevices.first(where: { $0.uid == curOut.uid && $0.outputChannels > 0 }) {
                updatedOut = match
            } else {
                newDisconnectedOut = DisconnectedAudioDevice(uid: curOut.uid, name: curOut.name)
                updatedOut = nil
                if missingName == nil { missingName = curOut.name }
            }
        }

        isSuppressingDidSet = true
        disconnectedInputDevice = newDisconnectedIn
        disconnectedOutputDevice = newDisconnectedOut
        selectedInputDevice = updatedIn
        selectedOutputDevice = updatedOut
        if let restoredInputChannel {
            selectedInputChannel = restoredInputChannel
        } else if let dev = updatedIn, selectedInputChannel >= dev.inputChannels {
            selectedInputChannel = max(0, dev.inputChannels - 1)
        }
        isSuppressingDidSet = false

        let waitingLabel = Self.waitingDeviceLabel(input: newDisconnectedIn, output: newDisconnectedOut)

        if missingName != nil {
            pendingReconnectStartWorkItem?.cancel()
            pendingReconnectStartWorkItem = nil
            if wasDesiredRunning || isAutoReconnectStartInFlight {
                shouldResumeEngineOnReconnect = true
                isAutoReconnectStartInFlight = false
                pendingReconfigWorkItem?.cancel()
                pendingReconfigWorkItem = nil
                latestPublishedVersion += 1
                let version = latestPublishedVersion
                resetLiveTelemetryOnMain()
                worker.stop(version: version)
            }
            if let waitingLabel {
                engineState = .waitingForReconnect(waitingLabel)
            }
        } else if let waitingLabel {
            engineState = .waitingForReconnect(waitingLabel)
        } else if reconnectedAnyDevice {
            if shouldResumeEngineOnReconnect {
                if hasAcousticFeedbackRisk {
                    shouldResumeEngineOnReconnect = false
                    isAutoReconnectStartInFlight = false
                    reconnectRetriesRemaining = 0
                    engineState = .autoStartSkipped("Auto-reconnect skipped: built-in microphone and speaker feedback risk.")
                } else if !isRunning, !engineState.isLoadingPlugin, engineState != .starting {
                    scheduleReconnectEngineStart(retriesRemaining: 1, delay: reconnectSettleDelay)
                }
            } else if case .waitingForReconnect = engineState {
                restoreIdleOrReadyState()
            }
        } else if wasDesiredRunning && engineStoppedUnexpectedly {
            logger.warning("Audio engine stopped unexpectedly after configuration change; reconfiguring.")
            scheduleReconfigurationIfNeeded()
        }
    }

    // MARK: - Private MainActor Helpers

    private static func matchReconnectedDevice(
        for disconnected: DisconnectedAudioDevice,
        in devices: [AudioDevice],
        isInput: Bool
    ) -> AudioDevice? {
        let eligible = devices.filter { isInput ? $0.inputChannels > 0 : $0.outputChannels > 0 }
        if let byUID = eligible.first(where: { $0.uid == disconnected.uid }) {
            return byUID
        }
        return eligible.first(where: { $0.name == disconnected.name })
    }

    private static func waitingDeviceLabel(
        input: DisconnectedAudioDevice?,
        output: DisconnectedAudioDevice?
    ) -> String? {
        switch (input, output) {
        case (let inDev?, let outDev?):
            return inDev.name == outDev.name ? inDev.name : "\(inDev.name) and \(outDev.name)"
        case (let inDev?, nil):
            return inDev.name
        case (nil, let outDev?):
            return outDev.name
        case (nil, nil):
            return nil
        }
    }

    private func restoreIdleOrReadyState() {
        if let loaded = loadedPlugin, activeUnit != nil {
            engineState = .ready(loaded, stoppedForSwitch: false)
        } else {
            engineState = .idle
        }
    }

    private func cancelPendingReconnect(restoreState: Bool) {
        pendingReconnectStartWorkItem?.cancel()
        pendingReconnectStartWorkItem = nil
        shouldResumeEngineOnReconnect = false
        isAutoReconnectStartInFlight = false
        reconnectRetriesRemaining = 0
        disconnectedInputDevice = nil
        disconnectedOutputDevice = nil
        if restoreState, case .waitingForReconnect = engineState {
            restoreIdleOrReadyState()
        }
    }

    private func clearReconnectWait(forInput: Bool) {
        let hadWait = pendingReconnectStartWorkItem != nil || shouldResumeEngineOnReconnect || isAutoReconnectStartInFlight || disconnectedInputDevice != nil || disconnectedOutputDevice != nil
        guard hadWait else { return }
        pendingReconnectStartWorkItem?.cancel()
        pendingReconnectStartWorkItem = nil
        shouldResumeEngineOnReconnect = false
        isAutoReconnectStartInFlight = false
        reconnectRetriesRemaining = 0
        if forInput {
            disconnectedInputDevice = nil
        } else {
            disconnectedOutputDevice = nil
        }
        if case .waitingForReconnect = engineState {
            if let remainingLabel = Self.waitingDeviceLabel(input: disconnectedInputDevice, output: disconnectedOutputDevice) {
                engineState = .waitingForReconnect(remainingLabel)
            } else {
                restoreIdleOrReadyState()
            }
        }
    }

    private func scheduleReconnectEngineStart(retriesRemaining: Int, delay: TimeInterval) {
        pendingReconnectStartWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self = self else { return }
                self.pendingReconnectStartWorkItem = nil
                guard self.shouldResumeEngineOnReconnect,
                      self.disconnectedInputDevice == nil,
                      self.disconnectedOutputDevice == nil,
                      self.selectedInputDevice != nil,
                      self.selectedOutputDevice != nil,
                      !self.isRunning,
                      !self.engineState.isLoadingPlugin,
                      self.engineState != .starting else {
                    return
                }
                if self.hasAcousticFeedbackRisk {
                    self.shouldResumeEngineOnReconnect = false
                    self.isAutoReconnectStartInFlight = false
                    self.reconnectRetriesRemaining = 0
                    self.engineState = .autoStartSkipped("Auto-reconnect skipped: built-in microphone and speaker feedback risk.")
                    return
                }
                self.reconnectRetriesRemaining = retriesRemaining
                self.isAutoReconnectStartInFlight = true
                self.startEngineInternal(isAutoReconnect: true)
            }
        }
        pendingReconnectStartWorkItem = workItem
        if delay <= 0 {
            DispatchQueue.main.async(execute: workItem)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
        }
    }

    private func cancelPendingLaunchAutoStart() {
        guard pendingLaunchAutoStart || engineState == .waitingForSavedDevice else { return }
        pendingLaunchAutoStart = false
        if engineState == .waitingForSavedDevice {
            if let loaded = loadedPlugin, activeUnit != nil {
                engineState = .ready(loaded, stoppedForSwitch: false)
            } else {
                engineState = .idle
            }
        }
    }

    private func attemptLaunchAutoStartIfNeeded() {
        guard pendingLaunchAutoStart else { return }
        guard activeUnit != nil, loadedPlugin != nil, !isRunning, !isBusy else { return }

        let missingExpectedInput = expectedLaunchInputUID.map { uid in
            !availableDevices.contains(where: { $0.uid == uid && $0.inputChannels > 0 })
        } ?? false
        let missingExpectedOutput = expectedLaunchOutputUID.map { uid in
            !availableDevices.contains(where: { $0.uid == uid && $0.outputChannels > 0 })
        } ?? false

        if missingExpectedInput || missingExpectedOutput || selectedInputDevice == nil || selectedOutputDevice == nil {
            engineState = .waitingForSavedDevice
            return
        }

        if hasAcousticFeedbackRisk {
            pendingLaunchAutoStart = false
            engineState = .autoStartSkipped("Auto-start skipped: built-in microphone and speaker feedback risk.")
            return
        }

        pendingLaunchAutoStart = false
        startEngine()
    }

    private func resetLiveTelemetryOnMain() {
        stopMeterTimer()
        endActivityAssertion()
        estimatedRoundTripLatencyMs = nil
        pluginLatencyMs = nil
        activeTransportMode = nil
        activeSampleRate = nil
    }

    private func currentSnapshot() -> RoutingSnapshot {
        RoutingSnapshot(
            input: selectedInputDevice,
            output: selectedOutputDevice,
            inputChannel: selectedInputChannel,
            bufferSize: selectedBufferSize
        )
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
            let plugin = self.selectedPlugin
            let generation = self.pluginLoadGeneration
            self.worker.reconfigureIfRunning(version: version, plugin: plugin, loadGeneration: generation, snapshot: snapshot)
        }
        pendingReconfigWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(50), execute: workItem)
    }

    private func beginActivityAssertion() {
        guard activityAssertion == nil else { return }
        activityAssertion = ActivityAssertion(reason: "Live Audio Hosting")
    }

    private func endActivityAssertion() {
        activityAssertion?.end()
        activityAssertion = nil
    }

    private func startMeterTimer() {
        meterTimer?.invalidate()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] timer in
            guard self != nil else {
                timer.invalidate()
                return
            }
            Task { @MainActor in
                guard let self = self, self.isRunning else { return }
                let (inRMS, inPeak, rawInPeak) = self.ringBuffer.consumeInputMetricsWithRawPeak()
                let (outRMS, outPeak) = self.ringBuffer.consumeOutputMetrics()
                self.meterModel.update(
                    inputRMS: inRMS,
                    inputPeak: inPeak,
                    rawInputPeak: rawInPeak,
                    outputRMS: outRMS,
                    outputPeak: outPeak
                )
                if self.inputGainModel.isCalibrating {
                    self.inputGainModel.recordCalibrationSample(rawPeak: rawInPeak)
                }
                let dspSnapshot = self.dspLoadMetrics.consumeSnapshot()
                self.cpuMeterModel.update(with: dspSnapshot)
            }
        }
    }

    private func stopMeterTimer() {
        meterTimer?.invalidate()
        meterTimer = nil
        inputGainModel.cancelCalibration()
        meterModel.reset()
        cpuMeterModel.reset()
    }
}
