import Foundation
import AVFoundation
import AudioToolbox
import Accelerate

/// Pre-allocated, lock-free real-time state for `InputChannelSelectAudioUnit`.
///
/// - Lifetime invariant: `setRingBuffer(_:)` stores an `Unmanaged` reference while the owning
///   `InputChannelSelectAudioUnit` retains the `AudioRingBuffer` strongly, ensuring zero ARC
///   traffic on the audio render thread.
private final class InputChannelSelectDSPState: @unchecked Sendable {
    private let channelIndex: UnsafeMutablePointer<PluckAtomicUInt32>
    private var ringBufferRef: Unmanaged<AudioRingBuffer>?

    private var inputChannelCount: Int = 0
    private var maxFrames: Int = 0
    private var inputBuffers: [UnsafeMutablePointer<Float>] = []
    private var inputBufferList: UnsafeMutablePointer<AudioBufferList>?
    private var outputScratch: UnsafeMutablePointer<Float>?

    init() {
        channelIndex = UnsafeMutablePointer<PluckAtomicUInt32>.allocate(capacity: 1)
        pluck_atomic_u32_init(channelIndex, 0)
    }

    deinit {
        deallocateScratch()
        channelIndex.deallocate()
    }

    func setChannelIndex(_ index: Int) {
        pluck_atomic_u32_store_relaxed(channelIndex, UInt32(max(0, index)))
    }

    func setRingBuffer(_ ringBuffer: AudioRingBuffer?) {
        ringBufferRef = ringBuffer.map { Unmanaged.passUnretained($0) }
    }

    func prepareForRender(inputChannelCount: Int, maxFrames: Int) {
        deallocateScratch()

        let safeChannels = max(1, inputChannelCount)
        let safeFrames = max(1, maxFrames)
        self.inputChannelCount = safeChannels
        self.maxFrames = safeFrames

        inputBuffers = (0..<safeChannels).map { _ in
            let ptr = UnsafeMutablePointer<Float>.allocate(capacity: safeFrames)
            ptr.initialize(repeating: 0.0, count: safeFrames)
            return ptr
        }

        let ablPtr = AudioBufferList.allocate(maximumBuffers: safeChannels).unsafeMutablePointer
        let abl = UnsafeMutableAudioBufferListPointer(ablPtr)
        let byteSize = UInt32(safeFrames * MemoryLayout<Float>.size)
        for ch in 0..<safeChannels {
            abl[ch] = AudioBuffer(
                mNumberChannels: 1,
                mDataByteSize: byteSize,
                mData: UnsafeMutableRawPointer(inputBuffers[ch])
            )
        }
        inputBufferList = ablPtr

        let outPtr = UnsafeMutablePointer<Float>.allocate(capacity: safeFrames)
        outPtr.initialize(repeating: 0.0, count: safeFrames)
        outputScratch = outPtr
    }

    func deallocateScratch() {
        for ptr in inputBuffers {
            ptr.deallocate()
        }
        inputBuffers.removeAll()

        if let ablPtr = inputBufferList {
            free(ablPtr)
            inputBufferList = nil
        }

        if let outPtr = outputScratch {
            outPtr.deallocate()
            outputScratch = nil
        }

        inputChannelCount = 0
        maxFrames = 0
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
        guard count <= maxFrames,
              inputChannelCount > 0,
              let inABLPtr = inputBufferList,
              let outScratch = outputScratch else {
            return kAudioUnitErr_TooManyFramesToProcess
        }

        let byteSize = UInt32(count * MemoryLayout<Float>.size)

        // Reset every input buffer descriptor before pulling, since upstream may redirect mData.
        let inABL = UnsafeMutableAudioBufferListPointer(inABLPtr)
        for ch in 0..<inputChannelCount {
            inABL[ch].mNumberChannels = 1
            inABL[ch].mDataByteSize = byteSize
            inABL[ch].mData = UnsafeMutableRawPointer(inputBuffers[ch])
        }

        var pullFlags = AudioUnitRenderActionFlags(rawValue: 0)
        let pullStatus = pullInputBlock(&pullFlags, timestamp, frameCount, 0, inABLPtr)
        guard pullStatus == noErr else { return pullStatus }

        let outABL = UnsafeMutableAudioBufferListPointer(outputData)
        guard !outABL.isEmpty else { return noErr }
        if outABL[0].mData == nil {
            outABL[0].mData = UnsafeMutableRawPointer(outScratch)
            outABL[0].mDataByteSize = byteSize
        }
        guard let dst = outABL[0].mData?.assumingMemoryBound(to: Float.self) else {
            return noErr
        }

        let selected = Int(pluck_atomic_u32_load_relaxed(channelIndex))
        if selected < inputChannelCount,
           let src = inABL[selected].mData?.assumingMemoryBound(to: Float.self) {
            if src != dst {
                dst.update(from: src, count: count)
            }
            if let rbRef = ringBufferRef {
                var rms: Float = 0.0
                var peak: Float = 0.0
                vDSP_rmsqv(dst, 1, &rms, vDSP_Length(count))
                vDSP_maxmgv(dst, 1, &peak, vDSP_Length(count))
                rbRef.takeUnretainedValue().recordInputMetrics(rms: rms, peak: peak)
            }
        } else {
            vDSP_vclr(dst, 1, vDSP_Length(count))
            ringBufferRef?.takeUnretainedValue().recordInputMetrics(rms: 0.0, peak: 0.0)
        }

        return noErr
    }
}

/// Zero-latency in-process Audio Unit extracting a single mono channel from an N-channel
/// non-interleaved Float32 input stream and recording inline RMS/peak input meter metrics.
final class InputChannelSelectAudioUnit: AUAudioUnit, @unchecked Sendable {
    static let componentDescription = AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: 0x50494E53,      // 'PINS'
        componentManufacturer: 0x504C434B, // 'PLCK'
        componentFlags: 0,
        componentFlagsMask: 0
    )

    private static let registered: Void = {
        AUAudioUnit.registerSubclass(
            InputChannelSelectAudioUnit.self,
            as: componentDescription,
            name: "Pluck Input Channel Select",
            version: 1
        )
    }()

    /// Synchronously instantiates and configures an `AVAudioUnitEffect` backed by `InputChannelSelectAudioUnit`.
    static func makeNode(
        inputFormat: AVAudioFormat,
        monoFormat: AVAudioFormat,
        inputChannel: Int,
        ringBuffer: AudioRingBuffer?
    ) throws -> (node: AVAudioUnitEffect, unit: InputChannelSelectAudioUnit) {
        _ = registered
        let node = AVAudioUnitEffect(audioComponentDescription: componentDescription)
        guard let unit = node.auAudioUnit as? InputChannelSelectAudioUnit else {
            throw NSError(
                domain: "InputChannelSelectAudioUnit",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to instantiate InputChannelSelectAudioUnit."]
            )
        }
        try unit.configure(
            inputFormat: inputFormat,
            monoFormat: monoFormat,
            inputChannel: inputChannel,
            ringBuffer: ringBuffer
        )
        return (node, unit)
    }

    private let dspState = InputChannelSelectDSPState()
    private var retainedRingBuffer: AudioRingBuffer?
    private var inputBus: AUAudioUnitBus
    private var outputBus: AUAudioUnitBus
    private var inputBusArrayStorage: AUAudioUnitBusArray!
    private var outputBusArrayStorage: AUAudioUnitBusArray!

    override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        guard let defaultFormat = AVAudioFormat(standardFormatWithSampleRate: 48000.0, channels: 1) else {
            throw NSError(
                domain: "InputChannelSelectAudioUnit",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "Failed to create default mono format."]
            )
        }
        inputBus = try AUAudioUnitBus(format: defaultFormat)
        outputBus = try AUAudioUnitBus(format: defaultFormat)
        inputBus.shouldAllocateBuffer = false
        outputBus.shouldAllocateBuffer = false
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
    override var channelCapabilities: [NSNumber]? { [-1, 1] }
    override var canProcessInPlace: Bool { false }
    override var latency: TimeInterval { 0.0 }
    override var tailTime: TimeInterval { 0.0 }

    func configure(
        inputFormat: AVAudioFormat,
        monoFormat: AVAudioFormat,
        inputChannel: Int,
        ringBuffer: AudioRingBuffer?
    ) throws {
        try inputBus.setFormat(inputFormat)
        try outputBus.setFormat(monoFormat)
        setInputChannel(inputChannel)
        setRingBuffer(ringBuffer)
    }

    func setInputChannel(_ channel: Int) {
        dspState.setChannelIndex(channel)
    }

    func setRingBuffer(_ ringBuffer: AudioRingBuffer?) {
        retainedRingBuffer = ringBuffer
        dspState.setRingBuffer(ringBuffer)
    }

    override func allocateRenderResources() throws {
        let inFmt = inputBus.format
        let outFmt = outputBus.format
        guard inFmt.commonFormat == .pcmFormatFloat32,
              !inFmt.isInterleaved,
              inFmt.channelCount >= 1,
              outFmt.commonFormat == .pcmFormatFloat32,
              !outFmt.isInterleaved,
              outFmt.channelCount == 1,
              abs(inFmt.sampleRate - outFmt.sampleRate) <= 1.0 else {
            setRenderResourcesAllocated(false)
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioUnitErr_FormatNotSupported))
        }
        try super.allocateRenderResources()
        dspState.prepareForRender(
            inputChannelCount: Int(inFmt.channelCount),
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
