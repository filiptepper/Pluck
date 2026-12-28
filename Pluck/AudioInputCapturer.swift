import Foundation
import AVFoundation
import CoreAudio
import AudioToolbox
import Accelerate

/// Real-time-safe mono Float32 resampler backed by CoreAudio's C `AudioConverter` API.
/// Performs zero heap allocations, zero Objective-C messaging, and zero ARC traffic per slice.
final class RealTimeMonoResampler {
    private static let noMoreInputDataStatus: OSStatus = 1

    private struct InputState {
        var data: UnsafePointer<Float>
        var remainingFrames: UInt32
    }

    private static let inputDataProc: AudioConverterComplexInputDataProc = { _, ioNumberDataPackets, ioData, _, inUserData in
        guard let userData = inUserData else {
            ioNumberDataPackets.pointee = 0
            return noMoreInputDataStatus
        }
        let statePtr = userData.assumingMemoryBound(to: InputState.self)
        let available = statePtr.pointee.remainingFrames
        guard available > 0 else {
            ioNumberDataPackets.pointee = 0
            return noMoreInputDataStatus
        }

        let framesToProvide = min(available, ioNumberDataPackets.pointee)
        let bytesToProvide = framesToProvide * UInt32(MemoryLayout<Float>.size)

        ioData.pointee.mNumberBuffers = 1
        ioData.pointee.mBuffers.mNumberChannels = 1
        ioData.pointee.mBuffers.mDataByteSize = bytesToProvide
        ioData.pointee.mBuffers.mData = UnsafeMutableRawPointer(mutating: statePtr.pointee.data)

        statePtr.pointee.data = statePtr.pointee.data.advanced(by: Int(framesToProvide))
        statePtr.pointee.remainingFrames -= framesToProvide
        ioNumberDataPackets.pointee = framesToProvide
        return noErr
    }

    private let converter: AudioConverterRef
    private let outputBuffer: UnsafeMutablePointer<Float>
    private let outputCapacityFrames: UInt32

    init(sourceSampleRate: Float64, targetSampleRate: Float64, maxInputFrames: UInt32 = 4096) throws {
        guard sourceSampleRate > 0, targetSampleRate > 0 else {
            throw NSError(
                domain: "RealTimeMonoResampler",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Invalid sample rates (\(sourceSampleRate) Hz -> \(targetSampleRate) Hz)."]
            )
        }

        var inDesc = AudioStreamBasicDescription(
            mSampleRate: sourceSampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 32,
            mReserved: 0
        )
        var outDesc = inDesc
        outDesc.mSampleRate = targetSampleRate

        var createdConverter: AudioConverterRef?
        let status = AudioConverterNew(&inDesc, &outDesc, &createdConverter)
        guard status == noErr, let converter = createdConverter else {
            throw NSError(
                domain: "RealTimeMonoResampler",
                code: Int(status),
                userInfo: [NSLocalizedDescriptionKey: "Sample rate mismatch: Input locked at \(Int(sourceSampleRate)) Hz vs Output \(Int(targetSampleRate)) Hz (\(status))."]
            )
        }

        let ratio = targetSampleRate / sourceSampleRate
        let dstCapacity = max(64, UInt32(ceil(Double(maxInputFrames) * ratio)) + 64)
        let buffer = UnsafeMutablePointer<Float>.allocate(capacity: Int(dstCapacity))
        buffer.initialize(repeating: 0.0, count: Int(dstCapacity))

        self.converter = converter
        self.outputBuffer = buffer
        self.outputCapacityFrames = dstCapacity
    }

    deinit {
        AudioConverterDispose(converter)
        outputBuffer.deallocate()
    }

    /// Converts `frameCount` input frames into `outputBuffer` and passes the converted slice to `consumer`.
    func process(input: UnsafePointer<Float>, frameCount: UInt32, consumer: (UnsafePointer<Float>, Int) -> Void) {
        guard frameCount > 0 else { return }

        var inputState = InputState(data: input, remainingFrames: frameCount)
        var outFrames = outputCapacityFrames
        var outBufferList = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(
                mNumberChannels: 1,
                mDataByteSize: outFrames * UInt32(MemoryLayout<Float>.size),
                mData: outputBuffer
            )
        )

        let status = withUnsafeMutablePointer(to: &inputState) { statePtr in
            AudioConverterFillComplexBuffer(
                converter,
                Self.inputDataProc,
                statePtr,
                &outFrames,
                &outBufferList,
                nil
            )
        }

        if (status == noErr || status == Self.noMoreInputDataStatus), outFrames > 0 {
            consumer(outputBuffer, Int(outFrames))
        }
    }
}

/// Dedicated CoreAudio HAL input capturer running on its own independent AUHAL stream.
///
/// - Lifetime invariant: `deinit` stops and disposes the underlying `AudioUnit` before
///   deallocating `sampleBuffer`, ensuring the `Unmanaged.passUnretained(self)` render
///   callback never outlives `self`.
final class AudioInputCapturer {
    private var unit: AudioUnit?
    private let ringBuffer: AudioRingBuffer
    private let recordMetrics: Bool

    private var bufferList: AudioBufferList
    private let sampleBuffer: UnsafeMutablePointer<Float>
    private let maxFrames: UInt32 = 4096

    // Optional pre-allocated C AudioConverter resampler for hardware-locked sample-rate mismatches.
    private let resampler: RealTimeMonoResampler?

    init(
        deviceID: AudioDeviceID,
        inputChannel: Int,
        captureSampleRate: Float64,
        targetSampleRate: Float64,
        bufferSize: UInt32,
        ringBuffer: AudioRingBuffer,
        recordMetrics: Bool = true
    ) throws {
        self.ringBuffer = ringBuffer
        self.recordMetrics = recordMetrics

        self.sampleBuffer = UnsafeMutablePointer<Float>.allocate(capacity: Int(maxFrames))
        self.sampleBuffer.initialize(repeating: 0.0, count: Int(maxFrames))
        self.bufferList = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(
                mNumberChannels: 1,
                mDataByteSize: maxFrames * UInt32(MemoryLayout<Float>.size),
                mData: sampleBuffer
            )
        )

        if abs(captureSampleRate - targetSampleRate) > 1.0 {
            do {
                self.resampler = try RealTimeMonoResampler(
                    sourceSampleRate: captureSampleRate,
                    targetSampleRate: targetSampleRate,
                    maxInputFrames: maxFrames
                )
            } catch {
                self.sampleBuffer.deallocate()
                throw error
            }
        } else {
            self.resampler = nil
        }

        var desc = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )

        guard let comp = AudioComponentFindNext(nil, &desc) else {
            throw NSError(domain: "AudioInputCapturer", code: -1, userInfo: [NSLocalizedDescriptionKey: "HALOutput component not found"])
        }

        var createdUnit: AudioUnit?
        var status = AudioComponentInstanceNew(comp, &createdUnit)
        guard let unit = createdUnit, status == noErr else {
            throw NSError(domain: "AudioInputCapturer", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Failed to create AudioComponentInstance (\(status))"])
        }
        self.unit = unit

        do {
            // 1. Enable input (bus 1)
            var enableIO: UInt32 = 1
            status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &enableIO, UInt32(MemoryLayout<UInt32>.size))
            guard status == noErr else {
                throw NSError(domain: "AudioInputCapturer", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Failed to enable input IO (\(status))"])
            }

            // 2. Disable output (bus 0)
            enableIO = 0
            status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &enableIO, UInt32(MemoryLayout<UInt32>.size))
            guard status == noErr else {
                throw NSError(domain: "AudioInputCapturer", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Failed to disable output IO (\(status))"])
            }

            // 3. Set input device
            var devID = deviceID
            status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &devID, UInt32(MemoryLayout<AudioDeviceID>.size))
            guard status == noErr else {
                throw NSError(domain: "AudioInputCapturer", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Failed to set input device (\(status))"])
            }

            // 4. Set stream format (bus 1 output scope)
            var streamDesc = AudioStreamBasicDescription(
                mSampleRate: captureSampleRate,
                mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
                mBytesPerPacket: 4,
                mFramesPerPacket: 1,
                mBytesPerFrame: 4,
                mChannelsPerFrame: 1,
                mBitsPerChannel: 32,
                mReserved: 0
            )
            status = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &streamDesc, UInt32(MemoryLayout<AudioStreamBasicDescription>.size))
            guard status == noErr else {
                throw NSError(domain: "AudioInputCapturer", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Failed to set stream format (\(status))"])
            }

            // 5. Set channel map (TN2091: Output scope, element 1)
            var channelMap = [Int32(inputChannel)]
            let channelMapSize = UInt32(MemoryLayout<Int32>.size * channelMap.count)
            status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_ChannelMap, kAudioUnitScope_Output, 1, &channelMap, channelMapSize)
            guard status == noErr else {
                throw NSError(domain: "AudioInputCapturer", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Failed to set input channel map (\(status))"])
            }

            // 6. Set maximum frames per slice before initialization (best effort on AUHAL)
            var maxSlice = maxFrames
            _ = AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxSlice, UInt32(MemoryLayout<UInt32>.size))

            // 7. Set requested buffer size (best effort; hardware may clamp)
            var bufSize = bufferSize
            _ = AudioUnitSetProperty(unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0, &bufSize, UInt32(MemoryLayout<UInt32>.size))

            // 8. Set input callback
            let selfPtr = Unmanaged.passUnretained(self).toOpaque()
            var callbackStruct = AURenderCallbackStruct(
                inputProc: { (inRefCon, ioActionFlags, inTimeStamp, _, inNumberFrames, _) -> OSStatus in
                    let capturer = Unmanaged<AudioInputCapturer>.fromOpaque(inRefCon).takeUnretainedValue()
                    return capturer.renderCallback(ioActionFlags: ioActionFlags, inTimeStamp: inTimeStamp, inNumberFrames: inNumberFrames)
                },
                inputProcRefCon: selfPtr
            )
            status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &callbackStruct, UInt32(MemoryLayout<AURenderCallbackStruct>.size))
            guard status == noErr else {
                throw NSError(domain: "AudioInputCapturer", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Failed to set input callback (\(status))"])
            }

            // 9. Initialize
            status = AudioUnitInitialize(unit)
            guard status == noErr else {
                throw NSError(domain: "AudioInputCapturer", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Failed to initialize AudioUnit (\(status))"])
            }
        } catch {
            AudioComponentInstanceDispose(unit)
            self.unit = nil
            throw error
        }
    }

    deinit {
        stop()
        if let u = unit {
            AudioUnitUninitialize(u)
            AudioComponentInstanceDispose(u)
        }
        sampleBuffer.deallocate()
    }

    func start() throws {
        guard let u = unit else { return }
        let status = AudioOutputUnitStart(u)
        guard status == noErr else {
            throw NSError(domain: "AudioInputCapturer", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "AudioOutputUnitStart failed (\(status))"])
        }
    }

    func stop() {
        guard let u = unit else { return }
        AudioOutputUnitStop(u)
    }

    private func renderCallback(
        ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
        inTimeStamp: UnsafePointer<AudioTimeStamp>,
        inNumberFrames: UInt32
    ) -> OSStatus {
        guard let u = unit else { return noErr }
        guard inNumberFrames <= maxFrames else {
            return kAudioUnitErr_TooManyFramesToProcess
        }

        bufferList.mBuffers.mDataByteSize = inNumberFrames * UInt32(MemoryLayout<Float>.size)

        let err = AudioUnitRender(u, ioActionFlags, inTimeStamp, 1, inNumberFrames, &bufferList)
        guard err == noErr else { return err }

        if let resampler = resampler {
            resampler.process(input: sampleBuffer, frameCount: inNumberFrames) { outPtr, outCount in
                ringBuffer.write(from: outPtr, count: outCount)
            }
        } else {
            ringBuffer.write(from: sampleBuffer, count: Int(inNumberFrames))
        }

        if recordMetrics {
            var rms: Float = 0.0
            var peak: Float = 0.0
            vDSP_rmsqv(sampleBuffer, 1, &rms, vDSP_Length(inNumberFrames))
            vDSP_maxmgv(sampleBuffer, 1, &peak, vDSP_Length(inNumberFrames))
            ringBuffer.recordInputMetrics(rms: rms, peak: peak)
        }

        return noErr
    }
}
