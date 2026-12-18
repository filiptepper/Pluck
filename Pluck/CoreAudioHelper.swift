import CoreAudio
import Foundation
import os

/// Represents a physical or virtual CoreAudio hardware device.
public struct AudioDevice: Identifiable, Hashable, Sendable {
    public var id: String { uid }
    public let deviceID: AudioDeviceID
    public let name: String
    public let uid: String
    public let inputChannels: Int
    public let outputChannels: Int
    public let sampleRate: Double
    public let isMultiOutput: Bool

    public init(
        deviceID: AudioDeviceID,
        name: String,
        uid: String,
        inputChannels: Int,
        outputChannels: Int,
        sampleRate: Double,
        isMultiOutput: Bool? = nil
    ) {
        self.deviceID = deviceID
        self.name = name
        self.uid = uid
        self.inputChannels = inputChannels
        self.outputChannels = outputChannels
        self.sampleRate = sampleRate
        self.isMultiOutput = isMultiOutput ?? uid.hasPrefix("~:AMS2_StackedOutput")
    }
}

/// Token managing the lifetime of a CoreAudio hardware property listener block.
public final class DeviceListenerToken: @unchecked Sendable {
    private let queue: DispatchQueue
    private let block: AudioObjectPropertyListenerBlock
    private var isInvalidated = false

    init(queue: DispatchQueue, block: @escaping AudioObjectPropertyListenerBlock) {
        self.queue = queue
        self.block = block
    }

    /// Removes the registered CoreAudio property listener. Idempotent.
    public func invalidate() {
        guard !isInvalidated else { return }
        isInvalidated = true
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            queue,
            block
        )
    }

    deinit {
        invalidate()
    }
}

/// Low-level CoreAudio HAL query and configuration helpers.
public final class CoreAudioHelper {
    public static let internalAggregateUIDPrefix = "pl.tepper.pluck.multiout"
    private static let logger = Logger(subsystem: "pl.tepper.Pluck", category: "CoreAudio")

    public struct SubDeviceInfo: Equatable, Sendable {
        public let uid: String
        public let driftCompensation: UInt32

        public init(uid: String, driftCompensation: UInt32) {
            self.uid = uid
            self.driftCompensation = driftCompensation
        }
    }

    private static func getAllDeviceIDs() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size)
        guard status == noErr, size > 0 else { return [] }

        let capacity = Int(size) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: kAudioObjectUnknown, count: capacity)
        status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceIDs)
        guard status == noErr else { return [] }

        let actualCount = min(capacity, Int(size) / MemoryLayout<AudioDeviceID>.size)
        return deviceIDs.prefix(actualCount).filter { $0 != kAudioObjectUnknown }
    }

    private static func getStringProperty(deviceID: AudioObjectID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfStr: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &cfStr)
        guard status == noErr, let retained = cfStr else { return nil }
        return retained.takeRetainedValue() as String
    }

    public static func isMultiOutputDevice(deviceID: AudioDeviceID, uid: String) -> Bool {
        var transportAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transportType: UInt32 = 0
        var transportSize = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectGetPropertyData(deviceID, &transportAddr, 0, nil, &transportSize, &transportType) == noErr,
           transportType == kAudioDeviceTransportTypeAggregate {
            var compAddr = AudioObjectPropertyAddress(
                mSelector: kAudioAggregateDevicePropertyComposition,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var compCF: Unmanaged<CFDictionary>?
            var compSize = UInt32(MemoryLayout<Unmanaged<CFDictionary>?>.size)
            if AudioObjectGetPropertyData(deviceID, &compAddr, 0, nil, &compSize, &compCF) == noErr,
               let dict = compCF?.takeRetainedValue() as? [String: Any],
               let stacked = dict[kAudioAggregateDeviceIsStackedKey] as? NSNumber {
                return stacked.intValue == 1
            }
        }
        return uid.hasPrefix("~:AMS2_StackedOutput")
    }

    public static func getAllDevices() -> [AudioDevice] {
        var devices: [AudioDevice] = []
        for deviceID in getAllDeviceIDs() {
            guard let uid = getStringProperty(deviceID: deviceID, selector: kAudioDevicePropertyDeviceUID),
                  !uid.isEmpty,
                  !uid.hasPrefix(internalAggregateUIDPrefix) else {
                continue
            }

            let name = getStringProperty(deviceID: deviceID, selector: kAudioDevicePropertyDeviceNameCFString) ?? "Unknown Device"
            let inputChannels = getChannelCount(deviceID: deviceID, isInput: true)
            let outputChannels = getChannelCount(deviceID: deviceID, isInput: false)
            let sampleRate = getNominalSampleRate(deviceID: deviceID)
            let multiOut = isMultiOutputDevice(deviceID: deviceID, uid: uid)

            devices.append(AudioDevice(
                deviceID: deviceID,
                name: name,
                uid: uid,
                inputChannels: inputChannels,
                outputChannels: outputChannels,
                sampleRate: sampleRate,
                isMultiOutput: multiOut
            ))
        }
        return devices
    }

    public static func getChannelCount(deviceID: AudioDeviceID, isInput: Bool) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: isInput ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size)
        guard status == noErr, size > 0 else { return 0 }

        let rawPtr = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { rawPtr.deallocate() }
        let bufferList = rawPtr.bindMemory(to: AudioBufferList.self, capacity: 1)

        status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, bufferList)
        guard status == noErr else { return 0 }

        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        var channelCount = 0
        for buffer in buffers {
            channelCount += Int(buffer.mNumberChannels)
        }
        return channelCount
    }

    public static func getBufferSize(deviceID: AudioDeviceID) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyBufferFrameSize,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var bufferSize: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &bufferSize)
        return status == noErr ? bufferSize : 0
    }

    public static func getBufferSizeRange(deviceID: AudioDeviceID) -> ClosedRange<UInt32>? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyBufferFrameSizeRange,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var range = AudioValueRange()
        var size = UInt32(MemoryLayout<AudioValueRange>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &range)
        guard status == noErr, range.mMinimum > 0, range.mMaximum >= range.mMinimum else { return nil }
        return UInt32(range.mMinimum)...UInt32(range.mMaximum)
    }

    public static func setBufferSize(deviceID: AudioDeviceID, size: UInt32) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyBufferFrameSize,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var targetSize = size
        if let range = getBufferSizeRange(deviceID: deviceID) {
            targetSize = min(max(size, range.lowerBound), range.upperBound)
        }
        let dataSize = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectSetPropertyData(deviceID, &address, 0, nil, dataSize, &targetSize)
        return status == noErr
    }

    /// Returns total hardware latency frames (device latency + safety offset + first stream latency).
    public static func getDeviceLatencyFrames(deviceID: AudioDeviceID, isInput: Bool) -> UInt32 {
        let scope: AudioObjectPropertyScope = isInput ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput
        var total: UInt32 = 0

        for selector in [kAudioDevicePropertyLatency, kAudioDevicePropertySafetyOffset] {
            var addr = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: scope,
                mElement: kAudioObjectPropertyElementMain
            )
            var val: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &val) == noErr {
                total += val
            }
        }

        var streamsAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var streamsSize: UInt32 = 0
        if AudioObjectGetPropertyDataSize(deviceID, &streamsAddr, 0, nil, &streamsSize) == noErr,
           streamsSize >= UInt32(MemoryLayout<AudioStreamID>.size) {
            let count = Int(streamsSize) / MemoryLayout<AudioStreamID>.size
            var streamIDs = [AudioStreamID](repeating: 0, count: count)
            if AudioObjectGetPropertyData(deviceID, &streamsAddr, 0, nil, &streamsSize, &streamIDs) == noErr,
               let firstStream = streamIDs.first {
                var streamLatAddr = AudioObjectPropertyAddress(
                    mSelector: kAudioStreamPropertyLatency,
                    mScope: kAudioObjectPropertyScopeGlobal,
                    mElement: kAudioObjectPropertyElementMain
                )
                var streamLat: UInt32 = 0
                var latSize = UInt32(MemoryLayout<UInt32>.size)
                if AudioObjectGetPropertyData(firstStream, &streamLatAddr, 0, nil, &latSize, &streamLat) == noErr {
                    total += streamLat
                }
            }
        }

        return total
    }

    public static func destroyAllOrphanedAggregateDevices() {
        for deviceID in getAllDeviceIDs() {
            if let uid = getStringProperty(deviceID: deviceID, selector: kAudioDevicePropertyDeviceUID),
               uid.hasPrefix(internalAggregateUIDPrefix) {
                logger.info("Destroying orphaned aggregate device \(uid, privacy: .public) (ID: \(deviceID))")
                _ = AudioHardwareDestroyAggregateDevice(deviceID)
            }
        }
    }

    public static func getDeviceID(for uid: String) -> AudioDeviceID? {
        for deviceID in getAllDeviceIDs() {
            if getStringProperty(deviceID: deviceID, selector: kAudioDevicePropertyDeviceUID) == uid {
                return deviceID
            }
        }
        return nil
    }

    public static func getSubDevices(for multiOutputDeviceID: AudioDeviceID) -> [SubDeviceInfo] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyOwnedObjects,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(multiOutputDeviceID, &addr, 0, nil, &size)
        guard status == noErr, size > 0 else { return [] }

        let capacity = Int(size) / MemoryLayout<AudioObjectID>.size
        var objectIDs = [AudioObjectID](repeating: 0, count: capacity)
        let err = AudioObjectGetPropertyData(multiOutputDeviceID, &addr, 0, nil, &size, &objectIDs)
        guard err == noErr else { return [] }

        let actualCount = min(capacity, Int(size) / MemoryLayout<AudioObjectID>.size)
        var subDevices: [SubDeviceInfo] = []
        for objID in objectIDs.prefix(actualCount) {
            var classID: AudioClassID = 0
            var classSize = UInt32(MemoryLayout<AudioClassID>.size)
            var classAddr = AudioObjectPropertyAddress(
                mSelector: kAudioObjectPropertyClass,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectGetPropertyData(objID, &classAddr, 0, nil, &classSize, &classID) == noErr,
               classID == kAudioSubDeviceClassID,
               let uid = getStringProperty(deviceID: objID, selector: kAudioDevicePropertyDeviceUID) {
                var driftAddr = AudioObjectPropertyAddress(
                    mSelector: kAudioSubDevicePropertyDriftCompensation,
                    mScope: kAudioObjectPropertyScopeGlobal,
                    mElement: kAudioObjectPropertyElementMain
                )
                var drift: UInt32 = (subDevices.isEmpty ? 0 : 1)
                var driftSize = UInt32(MemoryLayout<UInt32>.size)
                _ = AudioObjectGetPropertyData(objID, &driftAddr, 0, nil, &driftSize, &drift)
                subDevices.append(SubDeviceInfo(uid: uid, driftCompensation: drift))
            }
        }
        return subDevices
    }

    public static func getSubDeviceUIDs(for multiOutputDeviceID: AudioDeviceID) -> [String] {
        return getSubDevices(for: multiOutputDeviceID).map { $0.uid }
    }

    public static func createMultiOutputAggregate(for multiOutputDeviceID: AudioDeviceID) -> AudioDeviceID? {
        let subDevices = getSubDevices(for: multiOutputDeviceID)
        guard !subDevices.isEmpty else { return nil }

        var subDeviceDicts: [[String: Any]] = []
        let hasMasterClock = subDevices.contains { $0.driftCompensation == 0 }

        for (index, sub) in subDevices.enumerated() {
            let drift = hasMasterClock ? sub.driftCompensation : (index == 0 ? 0 : 1)
            subDeviceDicts.append([
                kAudioSubDeviceUIDKey: sub.uid,
                kAudioSubDeviceDriftCompensationKey: drift
            ])
        }

        let uniqueUID = "\(internalAggregateUIDPrefix).\(UUID().uuidString)"
        let desc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Pluck Output Aggregate",
            kAudioAggregateDeviceUIDKey: uniqueUID,
            kAudioAggregateDeviceSubDeviceListKey: subDeviceDicts,
            kAudioAggregateDeviceIsPrivateKey: true
        ]

        var aggID: AudioDeviceID = 0
        let status = AudioHardwareCreateAggregateDevice(desc as CFDictionary, &aggID)
        return status == noErr ? aggID : nil
    }

    @discardableResult
    public static func destroyAggregateDevice(_ deviceID: AudioDeviceID) -> Bool {
        let status = AudioHardwareDestroyAggregateDevice(deviceID)
        return status == noErr
    }

    public static func setNominalSampleRate(deviceID: AudioDeviceID, sampleRate: Double) -> Bool {
        var rateAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate = sampleRate
        let status = AudioObjectSetPropertyData(deviceID, &rateAddress, 0, nil, UInt32(MemoryLayout<Double>.size), &rate)
        return status == noErr
    }

    public static func getDefaultDeviceID(isInput: Bool) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: isInput ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
        return status == noErr && deviceID != 0 ? deviceID : nil
    }

    public static func getNominalSampleRate(deviceID: AudioDeviceID) -> Double {
        var rateAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var sampleRate: Double = 0.0
        var rateSize = UInt32(MemoryLayout<Double>.size)
        let status = AudioObjectGetPropertyData(deviceID, &rateAddress, 0, nil, &rateSize, &sampleRate)
        return status == noErr ? sampleRate : 0.0
    }

    /// Creates an AUHAL output channel map routing stereo channels [0, 1] only to the first
    /// stereo pair (or mono channel) of each subdevice, muting auxiliary channels with -1.
    public static func createOutputChannelMap(
        totalChannels: Int,
        subDeviceChannelCounts: [Int]? = nil
    ) -> [Int32] {
        guard totalChannels > 0 else { return [] }
        var channelMap = [Int32](repeating: -1, count: totalChannels)

        if let subCounts = subDeviceChannelCounts, !subCounts.isEmpty {
            var offset = 0
            for count in subCounts where count > 0 {
                guard offset < totalChannels else { break }
                channelMap[offset] = 0
                if count >= 2 && (offset + 1) < totalChannels {
                    channelMap[offset + 1] = 1
                }
                offset += count
            }
            return channelMap
        }

        channelMap[0] = 0
        if totalChannels >= 2 {
            channelMap[1] = 1
        }
        return channelMap
    }

    public static func addDevicesListener(
        queue: DispatchQueue = DispatchQueue(label: "pl.tepper.pluck.halListener"),
        block: @escaping @Sendable () -> Void
    ) -> DeviceListenerToken {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let listenerBlock: AudioObjectPropertyListenerBlock = { _, _ in
            block()
        }
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            queue,
            listenerBlock
        )
        return DeviceListenerToken(queue: queue, block: listenerBlock)
    }
}
