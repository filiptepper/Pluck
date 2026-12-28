import XCTest
import Combine
import AVFoundation
import AudioToolbox
import CoreAudio
import CoreMIDI
@testable import Pluck

// MARK: - Test Mocks

private final class MockAudioHardware: AudioHardwareProviding, @unchecked Sendable {
    private let lock = NSLock()
    var devices: [AudioDevice]
    var defaultInputID: AudioDeviceID?
    var defaultOutputID: AudioDeviceID?
    var bufferSizes: [AudioDeviceID: UInt32] = [:]
    var sampleRates: [AudioDeviceID: Double] = [:]
    var destroyedOrphansCount = 0
    var createdAggregateID: AudioDeviceID = 9000
    var listenerQueue: DispatchQueue?
    var listenerBlock: (@Sendable () -> Void)?

    init(devices: [AudioDevice], defaultInputID: AudioDeviceID? = nil, defaultOutputID: AudioDeviceID? = nil) {
        self.devices = devices
        self.defaultInputID = defaultInputID
        self.defaultOutputID = defaultOutputID
    }

    func destroyAllOrphanedAggregateDevices() {
        lock.lock()
        destroyedOrphansCount += 1
        lock.unlock()
    }

    func getAllDevices() -> [AudioDevice] {
        lock.lock()
        defer { lock.unlock() }
        return devices
    }

    func getDefaultDeviceID(isInput: Bool) -> AudioDeviceID? {
        lock.lock()
        defer { lock.unlock() }
        return isInput ? defaultInputID : defaultOutputID
    }

    func getBufferSize(deviceID: AudioDeviceID) -> UInt32 {
        lock.lock()
        defer { lock.unlock() }
        return bufferSizes[deviceID] ?? 128
    }

    func setBufferSize(deviceID: AudioDeviceID, size: UInt32) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        bufferSizes[deviceID] = size
        return true
    }

    func getNominalSampleRate(deviceID: AudioDeviceID) -> Double {
        lock.lock()
        defer { lock.unlock() }
        return sampleRates[deviceID] ?? 48000.0
    }

    func setNominalSampleRate(deviceID: AudioDeviceID, sampleRate: Double) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        sampleRates[deviceID] = sampleRate
        return true
    }

    func getChannelCount(deviceID: AudioDeviceID, isInput: Bool) -> Int {
        lock.lock()
        defer { lock.unlock() }
        guard let dev = devices.first(where: { $0.deviceID == deviceID }) else { return 0 }
        return isInput ? dev.inputChannels : dev.outputChannels
    }

    func getSubDeviceUIDs(for multiOutputDeviceID: AudioDeviceID) -> [String] { [] }

    func getDeviceID(for uid: String) -> AudioDeviceID? {
        lock.lock()
        defer { lock.unlock() }
        return devices.first(where: { $0.uid == uid })?.deviceID
    }

    func createMultiOutputAggregate(for multiOutputDeviceID: AudioDeviceID) -> AudioDeviceID? {
        createdAggregateID
    }

    @discardableResult
    func destroyAggregateDevice(_ deviceID: AudioDeviceID) -> Bool { true }

    func getDeviceLatencyFrames(deviceID: AudioDeviceID, isInput: Bool) -> UInt32 { 64 }

    func addDevicesListener(queue: DispatchQueue, block: @escaping @Sendable () -> Void) -> DeviceListenerToken? {
        lock.lock()
        self.listenerQueue = queue
        self.listenerBlock = block
        lock.unlock()
        return nil
    }

    func simulateDeviceListChange(_ newDevices: [AudioDevice]) {
        lock.lock()
        self.devices = newDevices
        let queue = self.listenerQueue
        let block = self.listenerBlock
        lock.unlock()
        if let queue, let block {
            queue.async(execute: block)
        }
    }
}

private final class MockAudioBackend: AudioBackendControlling, @unchecked Sendable {
    private let lock = NSLock()
    private var _activeEngineID: ObjectIdentifier? = nil
    private var _availableSubTypes: Set<OSType> = []
    private var _configureCount = 0
    private var _stopCount = 0
    private var _isRunning = false
    private var _shouldThrowOnStart = false
    private var _isConfiguring = false
    private var _configureGate: DispatchSemaphore? = nil
    private var _isInstantiatingPlugin = false
    private var _pluginLoadGate: DispatchGroup? = nil
    private var _appliedInputGains: [(Float, Bool)] = []
    private var _lastConfiguredInputGain: Float? = nil
    private var _lastConfiguredInputMuted: Bool? = nil
    private var _lastPreparedInputGain: Float? = nil
    private var _lastPreparedInputMuted: Bool? = nil
    private var _appliedOutputGains: [Float] = []
    private var _lastConfiguredOutputGain: Float? = nil
    private var _lastPreparedOutputGain: Float? = nil
    private var _lastPreferDirectMode: Bool? = nil
    private var _simulatedFallbackReason: String? = nil
    private var _lastDSPLoadMetrics: DSPLoadMetrics? = nil

    var lastDSPLoadMetrics: DSPLoadMetrics? {
        lock.withLock { _lastDSPLoadMetrics }
    }

    var isEngineRunning: Bool {
        lock.withLock { _isRunning }
    }

    var lastPreferDirectMode: Bool? {
        lock.withLock { _lastPreferDirectMode }
    }

    var simulatedFallbackReason: String? {
        get { lock.withLock { _simulatedFallbackReason } }
        set { lock.withLock { _simulatedFallbackReason = newValue } }
    }

    func setSimulatedEngineRunning(_ running: Bool) {
        lock.withLock { _isRunning = running }
    }

    var isInstantiatingPlugin: Bool {
        lock.withLock { _isInstantiatingPlugin }
    }

    var pluginLoadGate: DispatchGroup? {
        get { lock.withLock { _pluginLoadGate } }
        set { lock.withLock { _pluginLoadGate = newValue } }
    }

    var appliedInputGains: [(Float, Bool)] {
        lock.withLock { _appliedInputGains }
    }

    var lastConfiguredInputGain: Float? {
        lock.withLock { _lastConfiguredInputGain }
    }

    var lastConfiguredInputMuted: Bool? {
        lock.withLock { _lastConfiguredInputMuted }
    }

    var lastPreparedInputGain: Float? {
        lock.withLock { _lastPreparedInputGain }
    }

    var lastPreparedInputMuted: Bool? {
        lock.withLock { _lastPreparedInputMuted }
    }

    var appliedOutputGains: [Float] {
        lock.withLock { _appliedOutputGains }
    }

    var lastConfiguredOutputGain: Float? {
        lock.withLock { _lastConfiguredOutputGain }
    }

    var lastPreparedOutputGain: Float? {
        lock.withLock { _lastPreparedOutputGain }
    }

    var activeEngineID: ObjectIdentifier? {
        get { lock.withLock { _activeEngineID } }
        set { lock.withLock { _activeEngineID = newValue } }
    }

    var availableSubTypes: Set<OSType> {
        get { lock.withLock { _availableSubTypes } }
        set { lock.withLock { _availableSubTypes = newValue } }
    }

    var componentAvailable: Bool {
        get { lock.withLock { !_availableSubTypes.isEmpty } }
        set {
            lock.withLock {
                _availableSubTypes = newValue
                    ? Set(SupportedPlugin.allCases.map { $0.componentDescription.componentSubType })
                    : []
            }
        }
    }

    var configureCount: Int {
        lock.withLock { _configureCount }
    }

    var stopCount: Int {
        lock.withLock { _stopCount }
    }

    var isRunning: Bool {
        lock.withLock { _isRunning }
    }

    var shouldThrowOnStart: Bool {
        get { lock.withLock { _shouldThrowOnStart } }
        set { lock.withLock { _shouldThrowOnStart = newValue } }
    }

    var isConfiguring: Bool {
        lock.withLock { _isConfiguring }
    }

    var configureGate: DispatchSemaphore? {
        get { lock.withLock { _configureGate } }
        set { lock.withLock { _configureGate = newValue } }
    }

    /// When true, instantiation succeeds with a stand-in Apple effect instead of failing.
    var returnsStandInUnit: Bool {
        get { lock.withLock { _returnsStandInUnit } }
        set { lock.withLock { _returnsStandInUnit = newValue } }
    }
    private var _returnsStandInUnit = false

    /// Subtypes that fail instantiation even when `returnsStandInUnit` is true (simulates a stale
    /// macOS AudioComponentRegistrar cache entry for a deleted `.component` bundle).
    var failingSubTypes: Set<OSType> {
        get { lock.withLock { _failingSubTypes } }
        set { lock.withLock { _failingSubTypes = newValue } }
    }
    private var _failingSubTypes: Set<OSType> = []

    /// Number of instantiation attempts per component subtype.
    var instantiateCounts: [OSType: Int] {
        lock.withLock { _instantiateCounts }
    }
    private var _instantiateCounts: [OSType: Int] = [:]

    /// Optional hook invoked on `isComponentAvailable` after the initial count of calls.
    var isComponentAvailableOverride: ((AudioComponentDescription) -> Bool)? {
        get { lock.withLock { _isComponentAvailableOverride } }
        set { lock.withLock { _isComponentAvailableOverride = newValue } }
    }
    private var _isComponentAvailableOverride: ((AudioComponentDescription) -> Bool)? = nil

    /// Optional MIDI schedule block returned by `midiScheduleBlock(for:)` in tests.
    var customMIDIScheduleBlock: AUScheduleMIDIEventBlock? {
        get { lock.withLock { _customMIDIScheduleBlock } }
        set { lock.withLock { _customMIDIScheduleBlock = newValue } }
    }
    private var _customMIDIScheduleBlock: AUScheduleMIDIEventBlock? = nil

    func midiScheduleBlock(for audioUnit: AVAudioUnit?) -> AUScheduleMIDIEventBlock? {
        lock.withLock { _customMIDIScheduleBlock }
    }

    func isComponentAvailable(_ desc: AudioComponentDescription) -> Bool {
        let override = lock.withLock { _isComponentAvailableOverride }
        if let override {
            return override(desc)
        }
        return lock.withLock { _availableSubTypes.contains(desc.componentSubType) }
    }

    func instantiateAudioUnit(_ desc: AudioComponentDescription, completion: @escaping @Sendable (AVAudioUnit?, Error?) -> Void) {
        let (gate, useStandIn, shouldFail): (DispatchGroup?, Bool, Bool) = lock.withLock {
            _instantiateCounts[desc.componentSubType, default: 0] += 1
            return (_pluginLoadGate, _returnsStandInUnit, _failingSubTypes.contains(desc.componentSubType))
        }
        let finish: @Sendable () -> Void = {
            if useStandIn && !shouldFail {
                completion(AVAudioUnitDelay(), nil)
            } else {
                completion(nil, NSError(domain: "MockAudioBackend", code: -3000, userInfo: [NSLocalizedDescriptionKey: "The bundle couldn't be loaded because its executable couldn't be located."]))
            }
        }
        if let gate {
            lock.withLock { _isInstantiatingPlugin = true }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                gate.wait()
                self?.lock.withLock { self?._isInstantiatingPlugin = false }
                finish()
            }
            return
        }
        finish()
    }

    func preparePassively(audioUnit: AVAudioUnit, ringBuffer: AudioRingBuffer, inputGainDB: Float, inputMuted: Bool, outputGainDB: Float) {
        lock.withLock {
            _lastPreparedInputGain = inputGainDB
            _lastPreparedInputMuted = inputMuted
            _lastPreparedOutputGain = outputGainDB
        }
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
        let gate: DispatchSemaphore? = lock.withLock {
            _isConfiguring = true
            return _configureGate
        }
        gate?.wait()
        return try lock.withLock {
            _isConfiguring = false
            _configureCount += 1
            _lastConfiguredInputGain = inputGainDB
            _lastConfiguredInputMuted = inputMuted
            _lastConfiguredOutputGain = outputGainDB
            _lastPreferDirectMode = preferDirectMode
            _lastDSPLoadMetrics = dspLoadMetrics
            if _shouldThrowOnStart {
                throw NSError(domain: "MockAudioBackend", code: -2, userInfo: [NSLocalizedDescriptionKey: "Simulated start error"])
            }
            _isRunning = shouldStart
            if preferDirectMode {
                if let reason = _simulatedFallbackReason {
                    return .buffered(fallbackReason: reason)
                }
                return .direct
            }
            return .buffered(fallbackReason: nil)
        }
    }

    func setInputGain(gainDB: Float, isMuted: Bool) {
        lock.withLock {
            _appliedInputGains.append((gainDB, isMuted))
        }
    }

    func setOutputGainDB(_ gainDB: Float) {
        lock.withLock {
            _appliedOutputGains.append(gainDB)
        }
    }

    func stopAll() {
        lock.withLock {
            _stopCount += 1
            _isRunning = false
        }
    }
}

private final class MockUserDefaults: UserDefaults, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Any] = [:]

    override func object(forKey defaultName: String) -> Any? {
        lock.withLock { values[defaultName] }
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        lock.withLock { values[defaultName] = value }
    }
}

private struct MockMicrophonePermission: MicrophonePermissionProviding {
    func authorizationStatus() -> AVAuthorizationStatus { .authorized }

    func requestAccess(completion: @escaping @Sendable (Bool) -> Void) { completion(true) }
}

private final class MockMIDIHardware: MIDIHardwareProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var _sources: [MIDISource]
    private var _connectedSources: [MIDISource] = []
    private var _startCount = 0
    private var _stopCount = 0
    private var _onSetupChanged: (@Sendable () -> Void)?
    private var _onHardwareMessage: (@Sendable (MIDIEndpointRef, MIDIUniqueID, MIDIMessage) -> Void)?
    private var _onVirtualMessage: (@Sendable (MIDIMessage) -> Void)?

    var startResult = MIDIHardwareStartResult(clientReady: true, virtualPortReady: true, errorStatus: noErr)

    init(sources: [MIDISource] = []) {
        self._sources = sources
    }

    var sources: [MIDISource] {
        get { lock.withLock { _sources } }
        set { lock.withLock { _sources = newValue } }
    }

    var connectedSources: [MIDISource] {
        lock.withLock { _connectedSources }
    }

    var startCount: Int { lock.withLock { _startCount } }
    var stopCount: Int { lock.withLock { _stopCount } }

    func start(
        virtualPortName: String,
        onSetupChanged: @escaping @Sendable () -> Void,
        onHardwareMessage: @escaping @Sendable (MIDIEndpointRef, MIDIUniqueID, MIDIMessage) -> Void,
        onVirtualMessage: @escaping @Sendable (MIDIMessage) -> Void
    ) -> MIDIHardwareStartResult {
        lock.withLock {
            _startCount += 1
            _onSetupChanged = onSetupChanged
            _onHardwareMessage = onHardwareMessage
            _onVirtualMessage = onVirtualMessage
            return startResult
        }
    }

    func listSources() -> [MIDISource] {
        lock.withLock { _sources }
    }

    func connect(sources: [MIDISource]) {
        lock.withLock {
            _connectedSources = sources
        }
    }

    func stop() {
        lock.withLock {
            _stopCount += 1
            _connectedSources = []
            _onSetupChanged = nil
            _onHardwareMessage = nil
            _onVirtualMessage = nil
        }
    }

    func simulateSetupChanged(newSources: [MIDISource]) {
        let cb: (@Sendable () -> Void)? = lock.withLock {
            _sources = newSources
            return _onSetupChanged
        }
        cb?()
    }

    func simulateHardwareMessage(from source: MIDISource, message: MIDIMessage) {
        let cb: (@Sendable (MIDIEndpointRef, MIDIUniqueID, MIDIMessage) -> Void)? = lock.withLock {
            _onHardwareMessage
        }
        cb?(source.endpointRef, source.uniqueID, message)
    }

    func simulateVirtualMessage(_ message: MIDIMessage) {
        let cb: (@Sendable (MIDIMessage) -> Void)? = lock.withLock {
            _onVirtualMessage
        }
        cb?(message)
    }
}

// MARK: - Test Suite

final class PluckTests: XCTestCase {

    private func makeIsolatedDefaults() -> UserDefaults {
        MockUserDefaults()
    }

    private func makeStateDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PluckTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    @MainActor
    private func waitUntil(
        timeout: TimeInterval = 5.0,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else {
                XCTFail("Timed out waiting for condition.", file: file, line: line)
                return
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    // MARK: - Ring Buffer Tests

    func testAudioRingBufferWriteAndRead() {
        let ringBuffer = AudioRingBuffer(capacity: 1024)
        let count = 256
        let inputSamples: [Float] = (0..<count).map { Float($0) * 0.1 }

        let written = inputSamples.withUnsafeBufferPointer { ptr in
            ringBuffer.write(from: ptr.baseAddress!, count: count)
        }
        XCTAssertEqual(written, count)
        XCTAssertEqual(ringBuffer.availableToRead(), count)

        var outputSamples = [Float](repeating: 0.0, count: count)
        let readCount = outputSamples.withUnsafeMutableBufferPointer { ptr in
            ringBuffer.read(into: ptr.baseAddress!, count: count)
        }

        XCTAssertEqual(readCount, count)
        XCTAssertEqual(ringBuffer.availableToRead(), 0)
        for i in 0..<count {
            XCTAssertEqual(outputSamples[i], inputSamples[i], accuracy: 0.0001)
        }
    }

    func testAudioRingBufferReadZeroPaddingOnUnderrun() {
        let ringBuffer = AudioRingBuffer(capacity: 512)
        let inputSamples: [Float] = [1.0, 2.0, 3.0, 4.0]

        inputSamples.withUnsafeBufferPointer { ptr in
            _ = ringBuffer.write(from: ptr.baseAddress!, count: inputSamples.count)
        }

        let readCount = 8
        var outputSamples = [Float](repeating: -99.0, count: readCount)
        let actuallyRead = outputSamples.withUnsafeMutableBufferPointer { ptr in
            ringBuffer.read(into: ptr.baseAddress!, count: readCount)
        }

        XCTAssertEqual(actuallyRead, 4)
        XCTAssertEqual(outputSamples, [1.0, 2.0, 3.0, 4.0, 0.0, 0.0, 0.0, 0.0])
    }

    func testAudioRingBufferWraparound() {
        let ringBuffer = AudioRingBuffer(capacity: 64)
        let firstBatch: [Float] = (0..<40).map { Float($0) }
        firstBatch.withUnsafeBufferPointer { ptr in
            _ = ringBuffer.write(from: ptr.baseAddress!, count: 40)
        }

        var readBuf = [Float](repeating: 0.0, count: 40)
        readBuf.withUnsafeMutableBufferPointer { ptr in
            _ = ringBuffer.read(into: ptr.baseAddress!, count: 40)
        }

        let secondBatch: [Float] = (100..<140).map { Float($0) }
        secondBatch.withUnsafeBufferPointer { ptr in
            let written = ringBuffer.write(from: ptr.baseAddress!, count: 40)
            XCTAssertEqual(written, 40)
        }

        var secondRead = [Float](repeating: 0.0, count: 40)
        secondRead.withUnsafeMutableBufferPointer { ptr in
            _ = ringBuffer.read(into: ptr.baseAddress!, count: 40)
        }

        for i in 0..<40 {
            XCTAssertEqual(secondRead[i], secondBatch[i])
        }
    }

    func testAudioRingBufferOverflowProtection() {
        let ringBuffer = AudioRingBuffer(capacity: 64)
        let fillBatch = [Float](repeating: 1.0, count: 64)
        fillBatch.withUnsafeBufferPointer { ptr in
            XCTAssertEqual(ringBuffer.write(from: ptr.baseAddress!, count: 64), 64)
        }

        let overflowBatch = [Float](repeating: 99.0, count: 10)
        let overflowWritten = overflowBatch.withUnsafeBufferPointer { ptr in
            ringBuffer.write(from: ptr.baseAddress!, count: 10)
        }
        XCTAssertEqual(overflowWritten, 0)

        var readBuf = [Float](repeating: 0.0, count: 64)
        readBuf.withUnsafeMutableBufferPointer { ptr in
            _ = ringBuffer.read(into: ptr.baseAddress!, count: 64)
        }
        XCTAssertTrue(readBuf.allSatisfy { $0 == 1.0 })
    }

    func testAudioRingBufferDriftProtectionWithCrossfade() {
        let ringBuffer = AudioRingBuffer(capacity: 4096)
        let bigBatch: [Float] = (0..<2500).map { Float($0) }
        bigBatch.withUnsafeBufferPointer { ptr in
            _ = ringBuffer.write(from: ptr.baseAddress!, count: 2500)
        }

        var readBuf = [Float](repeating: 0.0, count: 128)
        readBuf.withUnsafeMutableBufferPointer { ptr in
            _ = ringBuffer.read(into: ptr.baseAddress!, count: 128, bufferSize: 128)
        }

        let remaining = ringBuffer.availableToRead()
        XCTAssertLessThanOrEqual(remaining, 512)
        // Post-crossfade samples (index 64..<128) must come from the recent window (around 1988 + i)
        XCTAssertEqual(readBuf[64], Float(2500 - 512 + 64), accuracy: 0.01)
    }

    func testAudioRingBufferConcurrentStressLossless() {
        let ringBuffer = AudioRingBuffer(capacity: 4096)
        ringBuffer.driftProtectionEnabled = false
        let totalSamples = 50_000
        let group = DispatchGroup()

        DispatchQueue.global(qos: .userInitiated).async(group: group) {
            var written = 0
            let temp = UnsafeMutablePointer<Float>.allocate(capacity: 128)
            defer { temp.deallocate() }

            while written < totalSamples {
                let chunkSize = min(128, totalSamples - written)
                for i in 0..<chunkSize {
                    temp[i] = Float(written + i + 1)
                }
                let n = ringBuffer.write(from: temp, count: chunkSize)
                written += n
                if n == 0 { usleep(50) }
            }
        }

        DispatchQueue.global(qos: .userInitiated).async(group: group) {
            var readCount = 0
            var expectedNext: Float = 1.0
            let temp = UnsafeMutablePointer<Float>.allocate(capacity: 128)
            defer { temp.deallocate() }

            while readCount < totalSamples {
                let avail = ringBuffer.availableToRead()
                if avail > 0 {
                    let toRead = min(avail, 128)
                    let actuallyRead = ringBuffer.read(into: temp, count: toRead)
                    XCTAssertEqual(actuallyRead, toRead)
                    for i in 0..<actuallyRead {
                        XCTAssertEqual(temp[i], expectedNext, "Out-of-order or corrupted sample at \(readCount + i)")
                        expectedNext += 1.0
                    }
                    readCount += actuallyRead
                } else {
                    usleep(50)
                }
            }
        }

        let result = group.wait(timeout: .now() + 5.0)
        XCTAssertEqual(result, .success, "Concurrent lossless stress test timed out or deadlocked.")
    }

    // MARK: - Output Channel Mapping Tests

    func testOutputChannelMapping() {
        XCTAssertEqual(CoreAudioHelper.createOutputChannelMap(totalChannels: 2), [0, 1])
        XCTAssertEqual(CoreAudioHelper.createOutputChannelMap(totalChannels: 1), [0])
        XCTAssertEqual(CoreAudioHelper.createOutputChannelMap(totalChannels: 4), [0, 1, -1, -1])
        XCTAssertEqual(CoreAudioHelper.createOutputChannelMap(totalChannels: 0), [])

        // Multi-Output: 18-ch interface + 2-ch headphones -> only 1-2 of each subdevice receive audio
        let expected20 = [0, 1] + [Int32](repeating: -1, count: 16) + [0, 1]
        XCTAssertEqual(
            CoreAudioHelper.createOutputChannelMap(totalChannels: 20, subDeviceChannelCounts: [18, 2]),
            expected20
        )

        // Multi-Output with mono first subdevice
        XCTAssertEqual(
            CoreAudioHelper.createOutputChannelMap(totalChannels: 3, subDeviceChannelCounts: [1, 2]),
            [0, 0, 1]
        )

        // Single-channel Multi-Output
        XCTAssertEqual(
            CoreAudioHelper.createOutputChannelMap(totalChannels: 1, subDeviceChannelCounts: [1]),
            [0]
        )
    }

    // MARK: - Hermetic Manager & State Machine Tests

    @MainActor
    func testAudioEngineManagerInitializationAndStop() {
        let guitarIn = AudioDevice(deviceID: 10, name: "Scarlett", uid: "scarlett-uid", inputChannels: 2, outputChannels: 2, sampleRate: 48000)
        let speakersOut = AudioDevice(deviceID: 20, name: "Headphones", uid: "hp-uid", inputChannels: 0, outputChannels: 2, sampleRate: 48000)
        let hardware = MockAudioHardware(devices: [guitarIn, speakersOut], defaultInputID: 10, defaultOutputID: 20)
        let backend = MockAudioBackend()
        let defaults = makeIsolatedDefaults()

        let manager = AudioEngineManager(hardware: hardware, backend: backend, userDefaults: defaults, stateDirectoryURL: makeStateDirectory())
        XCTAssertFalse(manager.isRunning)
        XCTAssertFalse(manager.isBypassed)
        XCTAssertEqual(hardware.destroyedOrphansCount, 0, "init() must be side-effect free.")

        manager.stopEngine()
        XCTAssertFalse(manager.isRunning)
    }

    @MainActor
    func testBypassTogglePersistsAndUpdatesState() {
        let defaults = makeIsolatedDefaults()
        let hardware = MockAudioHardware(devices: [])
        let backend = MockAudioBackend()
        let manager = AudioEngineManager(hardware: hardware, backend: backend, userDefaults: defaults, stateDirectoryURL: makeStateDirectory())

        XCTAssertFalse(manager.isBypassed)
        manager.toggleBypass()
        XCTAssertTrue(manager.isBypassed)
        XCTAssertTrue(defaults.bool(forKey: "pluck.isBypassed"))
    }

    @MainActor
    func testDoubleReconfigurationClampRegression() {
        let twoCh = AudioDevice(deviceID: 10, name: "2Ch Interface", uid: "2ch-uid", inputChannels: 2, outputChannels: 2, sampleRate: 48000)
        let oneCh = AudioDevice(deviceID: 11, name: "1Ch Interface", uid: "1ch-uid", inputChannels: 1, outputChannels: 0, sampleRate: 48000)
        let hardware = MockAudioHardware(devices: [twoCh, oneCh], defaultInputID: 10, defaultOutputID: 10)
        let backend = MockAudioBackend()
        let defaults = makeIsolatedDefaults()

        let manager = AudioEngineManager(hardware: hardware, backend: backend, userDefaults: defaults, stateDirectoryURL: makeStateDirectory())
        manager.selectedInputChannel = 1 // Channel 2
        XCTAssertEqual(manager.selectedInputChannel, 1)

        // Switching to a 1-channel device must clamp inputChannel to 0 without firing nested didSet storms
        manager.selectedInputDevice = oneCh
        XCTAssertEqual(manager.selectedInputChannel, 0)
    }

    @MainActor
    func testStopDuringStartRaceRegression() async {
        let dev = AudioDevice(deviceID: 10, name: "Interface", uid: "if-uid", inputChannels: 2, outputChannels: 2, sampleRate: 48000)
        let hardware = MockAudioHardware(devices: [dev], defaultInputID: 10, defaultOutputID: 10)
        let backend = MockAudioBackend()
        let configureGate = DispatchSemaphore(value: 0)
        backend.configureGate = configureGate
        let defaults = makeIsolatedDefaults()

        let manager = AudioEngineManager(hardware: hardware, backend: backend, microphonePermission: MockMicrophonePermission(), userDefaults: defaults, stateDirectoryURL: makeStateDirectory())
        var startCallbacks = 0
        manager.engineStartCallbackObserver = { startCallbacks += 1 }

        // Simulate start -> immediate panic stop
        manager.startEngine()
        await waitUntil { backend.isConfiguring }
        manager.stopEngine()
        configureGate.signal()
        await waitUntil { startCallbacks == 1 && !backend.isRunning }

        XCTAssertEqual(backend.configureCount, 1)
        XCTAssertFalse(manager.isRunning)
        XCTAssertFalse(backend.isRunning)
    }

    @MainActor
    func testUSBDisconnectStopsEngineInsteadOfBuiltInMic() async {
        let usb = AudioDevice(deviceID: 10, name: "Scarlett 2i2", uid: "usb-scarlett", inputChannels: 2, outputChannels: 2, sampleRate: 48000)
        let builtInMic = AudioDevice(deviceID: 11, name: "MacBook Pro Microphone", uid: "BuiltInMicrophoneDevice", inputChannels: 1, outputChannels: 0, sampleRate: 48000)
        let headphones = AudioDevice(deviceID: 12, name: "External Headphones", uid: "hp-uid", inputChannels: 0, outputChannels: 2, sampleRate: 48000)

        let hardware = MockAudioHardware(devices: [usb, builtInMic, headphones], defaultInputID: 10, defaultOutputID: 12)
        let backend = MockAudioBackend()
        let defaults = makeIsolatedDefaults()

        let manager = AudioEngineManager(hardware: hardware, backend: backend, microphonePermission: MockMicrophonePermission(), userDefaults: defaults, stateDirectoryURL: makeStateDirectory())
        manager.startEngine()
        await waitUntil { manager.isRunning }
        XCTAssertTrue(manager.isRunning)

        hardware.simulateDeviceListChange([builtInMic, headphones])
        await waitUntil { manager.engineState == .waitingForReconnect("Scarlett 2i2") && !backend.isRunning }

        XCTAssertEqual(manager.engineState, .waitingForReconnect("Scarlett 2i2"))
        XCTAssertEqual(manager.disconnectedInputDevice?.uid, "usb-scarlett")
        XCTAssertNil(manager.selectedInputDevice)
        XCTAssertFalse(backend.isRunning)
        XCTAssertEqual(backend.configureCount, 1, "The engine must not restart on the built-in microphone.")
    }

    @MainActor
    func testBuiltInMicAndSpeakersFlagFeedbackRisk() {
        let usb = AudioDevice(deviceID: 10, name: "Scarlett 2i2", uid: "usb-scarlett", inputChannels: 2, outputChannels: 2, sampleRate: 48000)
        let builtInMic = AudioDevice(deviceID: 11, name: "MacBook Pro Microphone", uid: "BuiltInMicrophoneDevice", inputChannels: 1, outputChannels: 0, sampleRate: 48000)
        let headphones = AudioDevice(deviceID: 12, name: "External Headphones", uid: "hp-uid", inputChannels: 0, outputChannels: 2, sampleRate: 48000)

        let hardware = MockAudioHardware(devices: [usb, builtInMic, headphones], defaultInputID: 10, defaultOutputID: 12)
        let backend = MockAudioBackend()
        let defaults = makeIsolatedDefaults()

        let manager = AudioEngineManager(hardware: hardware, backend: backend, userDefaults: defaults, stateDirectoryURL: makeStateDirectory())
        XCTAssertEqual(manager.selectedInputDevice?.uid, "usb-scarlett")
        XCTAssertFalse(manager.hasAcousticFeedbackRisk)

        // Verify built-in mic + built-in speaker flags feedback risk
        let builtInSpeaker = AudioDevice(deviceID: 13, name: "MacBook Pro Speakers", uid: "BuiltInSpeakerDevice", inputChannels: 0, outputChannels: 2, sampleRate: 48000)
        manager.selectedInputDevice = builtInMic
        manager.selectedOutputDevice = builtInSpeaker
        XCTAssertTrue(manager.hasAcousticFeedbackRisk)
    }

    func testNotificationObserverTokenRemovesObserverWhenReleasedOffThread() {
        let name = Notification.Name("pl.tepper.PluckTests.\(UUID().uuidString)")
        let delivered = DispatchSemaphore(value: 0)
        let observer = NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in
            delivered.signal()
        }
        // Unmanaged so the final release happens on the background queue, not on this thread
        let token = Unmanaged.passRetained(NotificationObserverToken(observer))

        NotificationCenter.default.post(name: name, object: nil)
        XCTAssertEqual(delivered.wait(timeout: .now()), .success, "The observer must fire while the token is alive.")

        let released = DispatchGroup()
        DispatchQueue.global().async(group: released) { token.release() }
        XCTAssertEqual(released.wait(timeout: .now() + 5.0), .success, "Releasing the token timed out or deadlocked.")

        NotificationCenter.default.post(name: name, object: nil)
        XCTAssertEqual(delivered.wait(timeout: .now()), .timedOut, "Releasing the token must remove the observer.")
    }

    @MainActor
    func testMeterModelLogarithmicDBAndClip() {
        let meter = AudioMeterModel()
        XCTAssertEqual(AudioMeterModel.linearToDB(0.0), -60.0)
        XCTAssertEqual(AudioMeterModel.linearToDB(1.0), 0.0, accuracy: 0.01)

        meter.update(inputRMS: 0.5, inputPeak: 1.0, outputRMS: 0.25, outputPeak: 0.5)
        XCTAssertTrue(meter.inputClipped)
        XCTAssertFalse(meter.outputClipped)

        meter.clearInputClip()
        XCTAssertFalse(meter.inputClipped)
    }

    func testMultiOutputDetection() {
        let multiOutput = AudioDevice(
            deviceID: 999,
            name: "OBS Recorder",
            uid: "~:AMS2_StackedOutput:0",
            inputChannels: 0,
            outputChannels: 2,
            sampleRate: 48000
        )
        let standardDevice = AudioDevice(
            deviceID: 998,
            name: "BlackHole 2ch",
            uid: "BlackHole2ch_UID",
            inputChannels: 2,
            outputChannels: 2,
            sampleRate: 48000
        )
        XCTAssertTrue(multiOutput.isMultiOutput)
        XCTAssertFalse(standardDevice.isMultiOutput)
    }

    // MARK: - Multi-Plugin Support Tests

    func testInitialPluginResolutionRules() {
        let both: [SupportedPlugin] = [.helixNative, .helixStadiumNative]

        // First launch with both installed: prefer Stadium unless legacy preset.plist exists
        XCTAssertEqual(
            SupportedPlugin.resolveInitialPlugin(available: both, savedRawValue: nil, hasLegacyHelixPreset: false),
            .helixStadiumNative
        )
        XCTAssertEqual(
            SupportedPlugin.resolveInitialPlugin(available: both, savedRawValue: nil, hasLegacyHelixPreset: true),
            .helixNative
        )

        // Saved preference wins when still installed
        XCTAssertEqual(
            SupportedPlugin.resolveInitialPlugin(available: both, savedRawValue: SupportedPlugin.helixNative.rawValue, hasLegacyHelixPreset: false),
            .helixNative
        )
        XCTAssertEqual(
            SupportedPlugin.resolveInitialPlugin(available: both, savedRawValue: SupportedPlugin.helixStadiumNative.rawValue, hasLegacyHelixPreset: true),
            .helixStadiumNative
        )

        // Saved preference removed -> fall back to remaining installed plugin
        XCTAssertEqual(
            SupportedPlugin.resolveInitialPlugin(available: [.helixStadiumNative], savedRawValue: SupportedPlugin.helixNative.rawValue, hasLegacyHelixPreset: true),
            .helixStadiumNative
        )

        // Neither installed -> nil
        XCTAssertNil(
            SupportedPlugin.resolveInitialPlugin(available: [], savedRawValue: SupportedPlugin.helixNative.rawValue, hasLegacyHelixPreset: true)
        )
    }

    func testMinimumEditorSizesPerPlugin() {
        XCTAssertEqual(SupportedPlugin.helixNative.minimumEditorSize, CGSize(width: 954, height: 425))
        XCTAssertEqual(SupportedPlugin.helixStadiumNative.minimumEditorSize, CGSize(width: 853, height: 600))
        // With no plugin installed, the placeholder gets the smallest minimum in each direction.
        XCTAssertEqual(SupportedPlugin.fallbackMinimumEditorSize, CGSize(width: 853, height: 425))
    }

    @MainActor
    func testManagerWithoutAStateDirectoryKeepsNoPresets() {
        let manager = AudioEngineManager(
            hardware: MockAudioHardware(devices: []),
            backend: MockAudioBackend(),
            userDefaults: makeIsolatedDefaults(),
            stateDirectoryURL: nil
        )
        XCTAssertNil(manager.pluginStateURL(for: .helixNative))
        XCTAssertNil(manager.pluginStateURL(for: .helixStadiumNative))
    }

    @MainActor
    func testWindowTitleAndSwitcherVisibilityByInstalledPlugins() throws {
        let tempDir = makeStateDirectory()

        let hardware = MockAudioHardware(devices: [])

        // Single plugin installed (Stadium only)
        let stadiumOnlyBackend = MockAudioBackend()
        stadiumOnlyBackend.availableSubTypes = [SupportedPlugin.helixStadiumNative.componentDescription.componentSubType]
        let managerSingle = AudioEngineManager(
            hardware: hardware,
            backend: stadiumOnlyBackend,
            userDefaults: makeIsolatedDefaults(),
            stateDirectoryURL: tempDir
        )
        XCTAssertTrue(managerSingle.hasAnySupportedPlugin)
        XCTAssertFalse(managerSingle.canSwitchPlugins)
        XCTAssertEqual(managerSingle.selectedPlugin, .helixStadiumNative)
        XCTAssertEqual(managerSingle.windowTitle, "Pluck — Helix Stadium Native")

        // Both installed without legacy preset -> defaults to Stadium, shows switcher, title is "Pluck"
        let bothBackend = MockAudioBackend()
        bothBackend.componentAvailable = true
        let managerBoth = AudioEngineManager(
            hardware: hardware,
            backend: bothBackend,
            userDefaults: makeIsolatedDefaults(),
            stateDirectoryURL: tempDir
        )
        XCTAssertTrue(managerBoth.canSwitchPlugins)
        XCTAssertEqual(managerBoth.selectedPlugin, .helixStadiumNative)
        XCTAssertEqual(managerBoth.windowTitle, "Pluck")
        XCTAssertNotEqual(
            managerBoth.pluginStateURL(for: .helixNative),
            managerBoth.pluginStateURL(for: .helixStadiumNative)
        )

        // Both installed WITH legacy preset.plist -> defaults to Helix Native
        let legacyURL = tempDir.appendingPathComponent("preset.plist")
        try Data().write(to: legacyURL)
        let managerLegacy = AudioEngineManager(
            hardware: hardware,
            backend: bothBackend,
            userDefaults: makeIsolatedDefaults(),
            stateDirectoryURL: tempDir
        )
        XCTAssertEqual(managerLegacy.selectedPlugin, .helixNative)
    }

    @MainActor
    func testPluginSelectionPersistenceRescanAndDiagnostics() throws {
        let tempDir = makeStateDirectory()

        let hardware = MockAudioHardware(devices: [])
        let backend = MockAudioBackend()
        let defaults = makeIsolatedDefaults()

        // Start with no plugins installed
        let manager = AudioEngineManager(
            hardware: hardware,
            backend: backend,
            userDefaults: defaults,
            stateDirectoryURL: tempDir
        )
        XCTAssertFalse(manager.hasAnySupportedPlugin)

        // Simulate installing both plugins and rescanning
        backend.componentAvailable = true
        manager.rescanPlugins()
        XCTAssertTrue(manager.hasAnySupportedPlugin)
        XCTAssertTrue(manager.canSwitchPlugins)
        XCTAssertEqual(manager.selectedPlugin, .helixStadiumNative)

        // Switch to Helix Native and verify UserDefaults + diagnostics
        manager.selectPlugin(.helixNative)
        XCTAssertEqual(manager.selectedPlugin, .helixNative)
        XCTAssertEqual(defaults.string(forKey: "pluck.selectedPlugin"), SupportedPlugin.helixNative.rawValue)

        let report = manager.buildDiagnosticsReport()
        XCTAssertTrue(report.contains("Active Plugin: Helix Native"))
        XCTAssertTrue(report.contains("Installed Plugins: Helix Native, Helix Stadium Native"))
        XCTAssertTrue(report.contains("Plugin:"))
    }

    @MainActor
    func testSwitchingToTheOtherPluginRelaunchesInsteadOfLoadingItInProcess() async throws {
        let tempDir = makeStateDirectory()

        let backend = MockAudioBackend()
        backend.componentAvailable = true
        backend.returnsStandInUnit = true
        let defaults = makeIsolatedDefaults()
        let manager = AudioEngineManager(
            hardware: MockAudioHardware(devices: []),
            backend: backend,
            userDefaults: defaults,
            stateDirectoryURL: tempDir
        )
        var relaunches = 0
        manager.relaunchHandler = { relaunches += 1; return true }

        manager.activate()
        await waitUntil { manager.pluginLoadedInProcess != nil }
        XCTAssertEqual(manager.pluginLoadedInProcess, .helixStadiumNative)
        let loadedUnit = try XCTUnwrap(manager.activeUnit)

        // Re-selecting the loaded plugin neither relaunches nor reloads.
        manager.selectPlugin(.helixStadiumNative)
        XCTAssertEqual(relaunches, 0)

        // Switching to the other plugin saves the choice and relaunches, leaving this process's plugin alone.
        manager.selectPlugin(.helixNative)
        XCTAssertEqual(relaunches, 1)
        XCTAssertEqual(manager.selectedPlugin, .helixNative)
        XCTAssertEqual(defaults.string(forKey: "pluck.selectedPlugin"), SupportedPlugin.helixNative.rawValue)
        XCTAssertTrue(manager.activeUnit === loadedUnit)
        XCTAssertEqual(manager.pluginLoadedInProcess, .helixStadiumNative)
    }

    @MainActor
    func testActivateFallsBackToStadiumWhenHelixNativeFailsToInstantiate() async throws {
        let tempDir = makeStateDirectory()

        // User previously selected Helix Native, then deleted OG Native while macOS AU cache
        // still reports it as registered (so instantiate fails for 6HPA, succeeds for 6C63).
        let defaults = makeIsolatedDefaults()
        defaults.set(SupportedPlugin.helixNative.rawValue, forKey: "pluck.selectedPlugin")

        let backend = MockAudioBackend()
        backend.componentAvailable = true
        backend.returnsStandInUnit = true
        backend.failingSubTypes = [SupportedPlugin.helixNative.componentDescription.componentSubType]

        let manager = AudioEngineManager(
            hardware: MockAudioHardware(devices: []),
            backend: backend,
            userDefaults: defaults,
            stateDirectoryURL: tempDir
        )
        XCTAssertEqual(manager.selectedPlugin, .helixNative)

        manager.activate()
        await waitUntil { manager.loadedPlugin == .helixStadiumNative && manager.activeUnit != nil }

        XCTAssertEqual(manager.selectedPlugin, .helixStadiumNative)
        XCTAssertEqual(manager.loadedPlugin, .helixStadiumNative)
        XCTAssertEqual(manager.engineState, .ready(.helixStadiumNative, stoppedForSwitch: false))
        XCTAssertEqual(defaults.string(forKey: "pluck.selectedPlugin"), SupportedPlugin.helixStadiumNative.rawValue)
    }

    @MainActor
    func testActivateStopsInErrorWhenAllInstalledPluginsFailToInstantiate() async throws {
        let tempDir = makeStateDirectory()

        let defaults = makeIsolatedDefaults()
        defaults.set(SupportedPlugin.helixNative.rawValue, forKey: "pluck.selectedPlugin")

        let backend = MockAudioBackend()
        backend.componentAvailable = true
        backend.returnsStandInUnit = false

        let manager = AudioEngineManager(
            hardware: MockAudioHardware(devices: []),
            backend: backend,
            userDefaults: defaults,
            stateDirectoryURL: tempDir
        )

        manager.activate()
        await waitUntil { manager.engineState.isError }

        XCTAssertNil(manager.activeUnit)
        XCTAssertEqual(backend.instantiateCounts[SupportedPlugin.helixNative.componentDescription.componentSubType], 1)
        XCTAssertEqual(backend.instantiateCounts[SupportedPlugin.helixStadiumNative.componentDescription.componentSubType], 1)
    }

    @MainActor
    func testUnavailableSelectedPluginFallsBackToRemainingInstalledPlugin() async throws {
        let tempDir = makeStateDirectory()

        let defaults = makeIsolatedDefaults()
        defaults.set(SupportedPlugin.helixNative.rawValue, forKey: "pluck.selectedPlugin")

        let backend = MockAudioBackend()
        backend.componentAvailable = true
        backend.returnsStandInUnit = true

        // Simulate Helix Native disappearing between initial detection and worker load.
        let lock = NSLock()
        var helixChecks = 0
        backend.isComponentAvailableOverride = { desc in
            if desc.componentSubType == SupportedPlugin.helixNative.componentDescription.componentSubType {
                let count = lock.withLock { () -> Int in
                    helixChecks += 1
                    return helixChecks
                }
                // Available during init() and activate() pre-check, gone when worker loads it.
                return count <= 2
            }
            return desc.componentSubType == SupportedPlugin.helixStadiumNative.componentDescription.componentSubType
        }

        let manager = AudioEngineManager(
            hardware: MockAudioHardware(devices: []),
            backend: backend,
            userDefaults: defaults,
            stateDirectoryURL: tempDir
        )
        manager.activate()

        await waitUntil { manager.loadedPlugin == .helixStadiumNative && manager.activeUnit != nil }

        XCTAssertEqual(manager.availablePlugins, [.helixStadiumNative])
        XCTAssertEqual(manager.selectedPlugin, .helixStadiumNative)
        XCTAssertEqual(manager.loadedPlugin, .helixStadiumNative)
        XCTAssertEqual(defaults.string(forKey: "pluck.selectedPlugin"), SupportedPlugin.helixStadiumNative.rawValue)
    }

    @MainActor
    func testRescanSwitchesWhenLoadedPluginIsDeletedAndRetryDoesNotDoubleLoad() async throws {
        let tempDir = makeStateDirectory()

        let defaults = makeIsolatedDefaults()
        defaults.set(SupportedPlugin.helixNative.rawValue, forKey: "pluck.selectedPlugin")

        let backend = MockAudioBackend()
        backend.componentAvailable = true
        backend.returnsStandInUnit = true

        let manager = AudioEngineManager(
            hardware: MockAudioHardware(devices: []),
            backend: backend,
            userDefaults: defaults,
            stateDirectoryURL: tempDir
        )
        var relaunches = 0
        manager.relaunchHandler = { relaunches += 1; return true }

        manager.activate()
        await waitUntil { manager.loadedPlugin == .helixNative }

        // User deletes OG Helix Native while Pluck is open, then clicks Rescan Plugins.
        backend.availableSubTypes = [SupportedPlugin.helixStadiumNative.componentDescription.componentSubType]
        manager.rescanPlugins()

        XCTAssertEqual(manager.availablePlugins, [.helixStadiumNative])
        XCTAssertEqual(manager.selectedPlugin, .helixStadiumNative)
        XCTAssertEqual(defaults.string(forKey: "pluck.selectedPlugin"), SupportedPlugin.helixStadiumNative.rawValue)
        XCTAssertEqual(relaunches, 1, "Rescanning after deleting the loaded plugin should switch/relaunch to the remaining plugin.")

        // Retry on a single-plugin load failure should only issue one instantiation attempt, not two.
        let retryBackend = MockAudioBackend()
        retryBackend.availableSubTypes = [SupportedPlugin.helixStadiumNative.componentDescription.componentSubType]
        retryBackend.returnsStandInUnit = false
        let retryManager = AudioEngineManager(
            hardware: MockAudioHardware(devices: []),
            backend: retryBackend,
            userDefaults: makeIsolatedDefaults(),
            stateDirectoryURL: tempDir
        )
        retryManager.activate()
        await waitUntil { retryManager.engineState.isError }
        XCTAssertEqual(retryBackend.instantiateCounts[SupportedPlugin.helixStadiumNative.componentDescription.componentSubType], 1)

        retryBackend.returnsStandInUnit = true
        retryManager.retryLoadingPlugin()
        await waitUntil { retryManager.loadedPlugin == .helixStadiumNative }
        XCTAssertEqual(retryBackend.instantiateCounts[SupportedPlugin.helixStadiumNative.componentDescription.componentSubType], 2)
    }

    func testAudioComponentBundleLocatorFiltersDeletedAndIncompleteBundles() throws {
        let tempDir = makeStateDirectory()

        func writeFakeComponent(
            name: String,
            type: String,
            subtype: String,
            manufacturer: String,
            executableName: String,
            createExecutable: Bool
        ) throws -> URL {
            let bundleURL = tempDir.appendingPathComponent("\(name).component", isDirectory: true)
            let contentsURL = bundleURL.appendingPathComponent("Contents", isDirectory: true)
            let macOSURL = contentsURL.appendingPathComponent("MacOS", isDirectory: true)
            try FileManager.default.createDirectory(at: macOSURL, withIntermediateDirectories: true)

            let plist: [String: Any] = [
                "CFBundleExecutable": executableName,
                "AudioComponents": [[
                    "type": type,
                    "subtype": subtype,
                    "manufacturer": manufacturer
                ]]
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: contentsURL.appendingPathComponent("Info.plist"))

            if createExecutable {
                try Data([0xCF, 0xFA, 0xED, 0xFE]).write(to: macOSURL.appendingPathComponent(executableName))
            }
            return bundleURL
        }

        // Empty directory -> neither plugin exists
        XCTAssertFalse(AudioComponentBundleLocator.hasInstalledBundle(matching: SupportedPlugin.helixNative.componentDescription, in: [tempDir]))
        XCTAssertFalse(AudioComponentBundleLocator.hasInstalledBundle(matching: SupportedPlugin.helixStadiumNative.componentDescription, in: [tempDir]))

        // Create both bundles
        let ogURL = try writeFakeComponent(
            name: "Helix Native",
            type: "aumf",
            subtype: "6HPA",
            manufacturer: "LSIX",
            executableName: "Helix Native",
            createExecutable: true
        )
        _ = try writeFakeComponent(
            name: "Helix Stadium Native",
            type: "aumf",
            subtype: "6C63",
            manufacturer: "LSIX",
            executableName: "Helix Stadium Native",
            createExecutable: true
        )
        XCTAssertTrue(AudioComponentBundleLocator.hasInstalledBundle(matching: SupportedPlugin.helixNative.componentDescription, in: [tempDir]))
        XCTAssertTrue(AudioComponentBundleLocator.hasInstalledBundle(matching: SupportedPlugin.helixStadiumNative.componentDescription, in: [tempDir]))

        // Delete OG Native bundle -> locator immediately returns false while Stadium remains true
        try FileManager.default.removeItem(at: ogURL)
        XCTAssertFalse(AudioComponentBundleLocator.hasInstalledBundle(matching: SupportedPlugin.helixNative.componentDescription, in: [tempDir]))
        XCTAssertTrue(AudioComponentBundleLocator.hasInstalledBundle(matching: SupportedPlugin.helixStadiumNative.componentDescription, in: [tempDir]))

        // Bundle without executable binary (partially deleted) -> rejected
        _ = try writeFakeComponent(
            name: "Helix Native",
            type: "aumf",
            subtype: "6HPA",
            manufacturer: "LSIX",
            executableName: "Helix Native",
            createExecutable: false
        )
        XCTAssertFalse(AudioComponentBundleLocator.hasInstalledBundle(matching: SupportedPlugin.helixNative.componentDescription, in: [tempDir]))
    }

    // MARK: - MIDI Support Tests

    func testMIDIMessageParsingFormattingAndUMPWordSkipping() throws {
        // 3-byte Control Change: Ch 1, CC 69 = 2 (Helix Snapshot 3)
        let ccWord: UInt32 = (0x2 << 28) | (0xB0 << 16) | (69 << 8) | 2
        let cc = try XCTUnwrap(MIDIMessage.parse(umpWord: ccWord))
        XCTAssertEqual(cc.byteCount, 3)
        XCTAssertEqual(cc.channel, 1)
        XCTAssertEqual(cc.shortDescription, "Ch 1 · CC 69 = 2")
        XCTAssertEqual(cc.helixHint, "Helix Snapshot 3")
        XCTAssertTrue(cc.detailTooltip.contains("Helix Snapshot 3"))

        // 2-byte Program Change: Ch 16, PC 12
        let pcWord: UInt32 = (0x2 << 28) | (0xCF << 16) | (12 << 8) | 99
        let pc = try XCTUnwrap(MIDIMessage.parse(umpWord: pcWord))
        XCTAssertEqual(pc.byteCount, 2)
        XCTAssertEqual(pc.channel, 16)
        XCTAssertEqual(pc.data1, 12)
        XCTAssertEqual(pc.data2, 0)
        XCTAssertEqual(pc.shortDescription, "Ch 16 · PC 12")
        XCTAssertEqual(pc.helixHint, "Helix Preset (PC 12)")

        // 2-byte Channel Pressure
        let cp = try XCTUnwrap(MIDIMessage.parse(status: 0xD2, data1: 77, data2: 55))
        XCTAssertEqual(cp.byteCount, 2)
        XCTAssertEqual(cp.channel, 3)
        XCTAssertEqual(cp.data2, 0)

        // Note On velocity 0 formats as Note Off
        let noteOffByVel = try XCTUnwrap(MIDIMessage.parse(status: 0x90, data1: 60, data2: 0))
        XCTAssertEqual(noteOffByVel.byteCount, 3)
        XCTAssertEqual(noteOffByVel.shortDescription, "Ch 1 · Note C4 off")

        // System Real-Time (Clock 0xF8, Active Sensing 0xFE) and SysEx (0xF0) are ignored
        XCTAssertNil(MIDIMessage.parse(status: 0xF8, data1: 0, data2: 0))
        XCTAssertNil(MIDIMessage.parse(status: 0xFE, data1: 0, data2: 0))
        XCTAssertNil(MIDIMessage.parse(status: 0xF0, data1: 0, data2: 0))

        // Multi-word SysEx7 (MT 0x3 = 2 words) whose 2nd word begins with nibble 0x2 must NOT parse as Channel Voice!
        let sysexWord0: UInt32 = 0x3006_7E7F
        let sysexWord1FakeMT2: UInt32 = (0x2 << 28) | (0xB0 << 16) | (68 << 8) | 127
        let clockWord: UInt32 = (0x1 << 28) | (0xF8 << 16)
        let validCCWord: UInt32 = (0x2 << 28) | (0xB0 << 16) | (68 << 8) | 127

        var decoded: [MIDIMessage] = []
        MIDIMessage.decodeUMPWords([sysexWord0, sysexWord1FakeMT2, clockWord, validCCWord]) { decoded.append($0) }
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded.first?.data1, 68)
        XCTAssertEqual(decoded.first?.helixHint, "Helix Tuner On (hardware only — use Learn)")

        // Hardware-only Helix defaults are flagged; commands Native handles directly are not
        XCTAssertEqual(MIDIMessage.controlChange(channel: 1, controller: 49, value: 127).helixHint, "Helix Footswitch 1 (hardware only — use Learn)")
        XCTAssertEqual(MIDIMessage.controlChange(channel: 1, controller: 64, value: 127).helixHint, "Helix Tap Tempo (hardware only — use Learn)")
        XCTAssertEqual(MIDIMessage.controlChange(channel: 1, controller: 32, value: 1).helixHint, "Helix Setlist 2 (send PC after)")
        XCTAssertEqual(MIDIMessage.controlChange(channel: 1, controller: 2, value: 64).helixHint, "Helix EXP 2 (hardware only — use Learn)")
        XCTAssertEqual(MIDIMessage.controlChange(channel: 1, controller: 69, value: 8).helixHint, "Helix Next Snapshot")

        // RefCon packing preserves endpointRef and negative uniqueIDs cleanly
        let packed = SystemMIDIHardware.packRefCon(endpointRef: 42, uniqueID: -123456)
        let (ep, uid) = SystemMIDIHardware.unpackRefCon(packed)
        XCTAssertEqual(ep, 42)
        XCTAssertEqual(uid, -123456)
    }

    @MainActor
    func testMIDISelectionPersistenceAndRouting() {
        let pedalA = MIDISource(endpointRef: 101, uniqueID: 5001, name: "MC6 Pro")
        let pedalB = MIDISource(endpointRef: 102, uniqueID: 5002, name: "Scarlett MIDI")
        let hw = MockMIDIHardware(sources: [pedalA, pedalB])
        let defaults = makeIsolatedDefaults()

        let midi = MIDIManager(hardware: hw, userDefaults: defaults)
        XCTAssertEqual(midi.selection, .allDevices)
        midi.activate()
        XCTAssertEqual(hw.connectedSources, [pedalA, pedalB])

        // Isolate virtual port: disconnects hardware sources
        midi.selection = .virtualPort
        XCTAssertEqual(hw.connectedSources, [])

        // Select specific hardware device
        midi.selection = .device(uniqueID: pedalA.uniqueID, name: pedalA.name)
        XCTAssertEqual(hw.connectedSources, [pedalA])
        XCTAssertNil(midi.disconnectedSelectedDevice)

        // Restore in a fresh manager instance
        let restored = MIDIManager(hardware: hw, userDefaults: defaults)
        XCTAssertEqual(restored.selection, .device(uniqueID: pedalA.uniqueID, name: pedalA.name))
        restored.activate()
        XCTAssertEqual(hw.connectedSources, [pedalA])

        // Off disconnects hardware and persists
        restored.selection = .off
        XCTAssertEqual(hw.connectedSources, [])
        let restoredOff = MIDIManager(hardware: hw, userDefaults: defaults)
        XCTAssertEqual(restoredOff.selection, .off)

        midi.stop()
        restored.stop()
    }

    @MainActor
    func testMIDIHotPlugDisconnectAndNameFallbackReconnect() {
        let cheapCable = MIDISource(endpointRef: 201, uniqueID: 0, name: "USB MIDI Interface")
        let hw = MockMIDIHardware(sources: [cheapCable])
        let defaults = makeIsolatedDefaults()

        let midi = MIDIManager(hardware: hw, userDefaults: defaults)
        midi.activate()
        midi.selection = .device(uniqueID: 0, name: cheapCable.name)
        XCTAssertEqual(hw.connectedSources, [cheapCable])
        XCTAssertNil(midi.disconnectedSelectedDevice)

        // Unplug device: keeps saved preference and surfaces Disconnected state
        hw.sources = []
        midi.refreshSources()
        XCTAssertEqual(hw.connectedSources, [])
        XCTAssertEqual(midi.disconnectedSelectedDevice?.name, cheapCable.name)
        XCTAssertEqual(midi.selection, .device(uniqueID: 0, name: cheapCable.name))

        // Replug on a new endpointRef with uniqueID == 0: matches by displayName and reconnects
        let replugged = MIDISource(endpointRef: 305, uniqueID: 0, name: "USB MIDI Interface")
        hw.sources = [replugged]
        midi.refreshSources()
        XCTAssertNil(midi.disconnectedSelectedDevice)
        XCTAssertEqual(hw.connectedSources, [replugged])

        midi.stop()
    }

    @MainActor
    func testMIDIForwardingLifecycleDiagnosticsAndTestMIDI() async throws {
        let pedal = MIDISource(endpointRef: 11, uniqueID: 777, name: "Airstep")
        let midiHW = MockMIDIHardware(sources: [pedal])
        let inputDev = AudioDevice(deviceID: 1, name: "Guitar In", uid: "in-1", inputChannels: 2, outputChannels: 0, sampleRate: 48000, isMultiOutput: false)
        let outputDev = AudioDevice(deviceID: 2, name: "Headphones", uid: "out-1", inputChannels: 0, outputChannels: 2, sampleRate: 48000, isMultiOutput: false)
        let audioHW = MockAudioHardware(devices: [inputDev, outputDev], defaultInputID: 1, defaultOutputID: 2)
        let backend = MockAudioBackend()
        backend.componentAvailable = true
        backend.returnsStandInUnit = true

        let capturedLock = NSLock()
        var captured: [(AUEventSampleTime, UInt8, [UInt8])] = []
        backend.customMIDIScheduleBlock = { sampleTime, cable, length, bytesPtr in
            let bytes = Array(UnsafeBufferPointer(start: bytesPtr, count: length))
            capturedLock.withLock {
                captured.append((sampleTime, cable, bytes))
            }
        }

        let defaults = makeIsolatedDefaults()
        let engine = AudioEngineManager(
            hardware: audioHW,
            backend: backend,
            microphonePermission: MockMicrophonePermission(),
            midiHardware: midiHW,
            userDefaults: defaults,
            stateDirectoryURL: makeStateDirectory()
        )

        var bleOpened = 0
        engine.midiManager.bluetoothWindowPresenter = { bleOpened += 1 }
        engine.midiManager.showBluetoothMIDIWindow()
        XCTAssertEqual(bleOpened, 1)

        engine.activate()
        // Wait for stand-in plugin load
        await waitUntil { engine.activeUnit != nil }
        XCTAssertNotNil(engine.activeUnit)

        // While stopped: MIDI is monitored (amber LED, logged) but NOT forwarded to AU
        midiHW.simulateHardwareMessage(from: pedal, message: .controlChange(channel: 1, controller: 69, value: 2))
        await waitUntil { engine.midiManager.activityModel.lastEvent != nil }
        XCTAssertEqual(engine.midiManager.activityModel.lastEvent?.delivery, .engineStopped)
        XCTAssertEqual(engine.midiManager.activityModel.lastEvent?.sourceName, "Airstep")
        XCTAssertEqual(engine.midiManager.activityModel.activeLEDState, .engineStopped)
        XCTAssertEqual(engine.midiManager.forwardingState, .engineStopped)
        XCTAssertEqual(engine.midiManager.sendNextSnapshotTest(), .engineStopped)
        XCTAssertTrue(capturedLock.withLock { captured.isEmpty })

        // Start audio engine: MIDI now forwards to AU with AUEventSampleTimeImmediate and exact lengths
        engine.startEngine()
        await waitUntil { engine.isRunning }
        XCTAssertTrue(engine.isRunning)

        // Badge state follows the attached AU sink (published via a MainActor hop)
        await waitUntil { engine.midiManager.forwardingState == .forwarding }
        XCTAssertEqual(engine.midiManager.forwardingState, .forwarding)

        // 3-byte CC from hardware + 2-byte PC from virtual port + Test MIDI helpers
        midiHW.simulateHardwareMessage(from: pedal, message: .controlChange(channel: 1, controller: 69, value: 3))
        midiHW.simulateVirtualMessage(.programChange(channel: 2, program: 5))
        XCTAssertEqual(engine.midiManager.sendNextSnapshotTest(channel: 1), .forwarded)
        XCTAssertEqual(engine.midiManager.sendPrevSnapshotTest(channel: 1), .forwarded)

        let capturedSnapshot = capturedLock.withLock { captured }
        XCTAssertEqual(capturedSnapshot.count, 4)
        XCTAssertEqual(capturedSnapshot[0].0, AUEventSampleTimeImmediate)
        XCTAssertEqual(capturedSnapshot[0].1, 0)
        XCTAssertEqual(capturedSnapshot[0].2, [0xB0, 69, 3])
        XCTAssertEqual(capturedSnapshot[1].2, [0xC1, 5])         // 2-byte Program Change!
        XCTAssertEqual(capturedSnapshot[2].2, [0xB0, 69, 8])     // Next Snapshot
        XCTAssertEqual(capturedSnapshot[3].2, [0xB0, 69, 9])     // Prev Snapshot

        // Off mutes virtual port too
        engine.midiManager.selection = .off
        XCTAssertEqual(engine.midiManager.forwardingState, .off)
        midiHW.simulateVirtualMessage(.programChange(channel: 1, program: 1))
        XCTAssertEqual(capturedLock.withLock { captured.count }, 4)

        // Diagnostics includes MIDI state
        let report = engine.buildDiagnosticsReport()
        XCTAssertTrue(report.contains("MIDI Selection: Off"))
        XCTAssertTrue(report.contains("MIDI Virtual Port ('Pluck'): Active"))
        XCTAssertTrue(report.contains("Airstep [uid=777]"))

        // Stop engine detaches sink cleanly
        engine.stopEngineSynchronouslyForTermination()
        XCTAssertEqual(midiHW.stopCount, 1)
    }

    @MainActor
    func testMIDIConcurrentProducersAndSinkTogglingUnderTSan() async {
        let pedal = MIDISource(endpointRef: 1, uniqueID: 99, name: "Burst Pedal")
        let hw = MockMIDIHardware(sources: [pedal])
        let midi = MIDIManager(hardware: hw, userDefaults: makeIsolatedDefaults())
        midi.activate()

        let counterLock = NSLock()
        var deliveredCount = 0
        let block: AUScheduleMIDIEventBlock = { _, _, _, _ in
            counterLock.withLock { deliveredCount += 1 }
        }

        let group = DispatchGroup()
        let q1 = DispatchQueue(label: "test.midi.hw", attributes: .concurrent)
        let q2 = DispatchQueue(label: "test.midi.virt", attributes: .concurrent)
        let q3 = DispatchQueue(label: "test.midi.sink", attributes: .concurrent)

        group.enter()
        q1.async {
            for i in 0..<200 {
                hw.simulateHardwareMessage(from: pedal, message: .controlChange(channel: 1, controller: 1, value: UInt8(i % 128)))
            }
            group.leave()
        }

        group.enter()
        q2.async {
            for i in 0..<200 {
                hw.simulateVirtualMessage(.programChange(channel: 1, program: UInt8(i % 128)))
            }
            group.leave()
        }

        group.enter()
        q3.async {
            for i in 0..<50 {
                if i % 2 == 0 {
                    midi.attachAudioUnitSink(block)
                } else {
                    midi.detachAudioUnitSink()
                }
            }
            group.leave()
        }

        XCTAssertEqual(group.wait(timeout: .now() + 5), .success)
        try? await Task.sleep(nanoseconds: 150_000_000)

        let diagnostics = midi.buildDiagnosticsSection()
        XCTAssertTrue(diagnostics.contains("received=400"))
        XCTAssertLessThanOrEqual(midi.activityModel.recentEvents.count, MIDIActivityModel.maxHistoryCount)

        // After the toggling storm, an attached sink delivers exactly one message per send
        midi.attachAudioUnitSink(block)
        let before = counterLock.withLock { deliveredCount }
        hw.simulateHardwareMessage(from: pedal, message: .controlChange(channel: 1, controller: 1, value: 1))
        XCTAssertEqual(counterLock.withLock { deliveredCount }, before + 1)

        midi.stop()
    }

    @MainActor
    func testMIDINoPluginMIDIFallbackWhenAudioUnitHasNoScheduleBlock() async {
        let pedal = MIDISource(endpointRef: 21, uniqueID: 888, name: "FootCtrlPlus")
        let midiHW = MockMIDIHardware(sources: [pedal])
        let inputDev = AudioDevice(deviceID: 1, name: "Guitar In", uid: "in-1", inputChannels: 2, outputChannels: 0, sampleRate: 48000, isMultiOutput: false)
        let outputDev = AudioDevice(deviceID: 2, name: "Headphones", uid: "out-1", inputChannels: 0, outputChannels: 2, sampleRate: 48000, isMultiOutput: false)
        let audioHW = MockAudioHardware(devices: [inputDev, outputDev], defaultInputID: 1, defaultOutputID: 2)
        let backend = MockAudioBackend()
        backend.componentAvailable = true
        backend.returnsStandInUnit = true
        backend.customMIDIScheduleBlock = nil

        let engine = AudioEngineManager(
            hardware: audioHW,
            backend: backend,
            microphonePermission: MockMicrophonePermission(),
            midiHardware: midiHW,
            userDefaults: makeIsolatedDefaults(),
            stateDirectoryURL: makeStateDirectory()
        )
        engine.activate()
        await waitUntil { engine.activeUnit != nil }

        engine.startEngine()
        await waitUntil { engine.isRunning }
        await waitUntil { engine.midiManager.forwardingState == .noPluginMIDI }

        XCTAssertEqual(engine.midiManager.forwardingState, .noPluginMIDI)
        XCTAssertEqual(engine.midiManager.sendNextSnapshotTest(), .noPluginMIDI)
        XCTAssertEqual(engine.midiManager.activityModel.lastEvent?.delivery, .noPluginMIDI)
        XCTAssertTrue(engine.buildDiagnosticsReport().contains("MIDI Forwarding: No Plugin MIDI Block"))

        engine.stopEngineSynchronouslyForTermination()
    }

    // MARK: - Output Gain Tests

    func testOutputGainMappingSteppingStorageAndFormatting() {
        // Clamping edge cases
        XCTAssertEqual(OutputGain.clamp(.nan), 0.0)
        XCTAssertEqual(OutputGain.clamp(.infinity), 12.0)
        XCTAssertTrue(OutputGain.isMuted(OutputGain.clamp(-.infinity)))
        XCTAssertTrue(OutputGain.isMuted(OutputGain.clamp(-65.0)))
        XCTAssertEqual(OutputGain.clamp(24.0), 12.0)
        XCTAssertEqual(OutputGain.clamp(-0.02), 0.0)

        // Linear gain conversion
        XCTAssertEqual(OutputGain.linearGain(for: -.infinity), 0.0)
        XCTAssertEqual(OutputGain.linearGain(for: 0.0), 1.0, accuracy: 0.0001)
        XCTAssertEqual(OutputGain.linearGain(for: 6.0), 1.99526, accuracy: 0.001)
        XCTAssertEqual(OutputGain.linearGain(for: 12.0), 3.98107, accuracy: 0.001)

        // Slider <-> dB round-trips at anchors
        XCTAssertTrue(OutputGain.isMuted(OutputGain.db(fromSliderPosition: 0.0)))
        XCTAssertEqual(OutputGain.sliderPosition(for: -.infinity), 0.0, accuracy: 0.0001)

        XCTAssertEqual(OutputGain.db(fromSliderPosition: 0.01), -60.0, accuracy: 0.05)
        XCTAssertEqual(OutputGain.sliderPosition(for: -60.0), 0.01, accuracy: 0.0001)

        XCTAssertEqual(OutputGain.db(fromSliderPosition: 0.40), -12.0, accuracy: 0.05)
        XCTAssertEqual(OutputGain.sliderPosition(for: -12.0), 0.40, accuracy: 0.0001)

        XCTAssertEqual(OutputGain.db(fromSliderPosition: OutputGain.unitySliderPosition), 0.0, accuracy: 0.0001)
        XCTAssertEqual(OutputGain.sliderPosition(for: 0.0), OutputGain.unitySliderPosition, accuracy: 0.0001)

        XCTAssertEqual(OutputGain.db(fromSliderPosition: 1.0), 12.0, accuracy: 0.0001)
        XCTAssertEqual(OutputGain.sliderPosition(for: 12.0), 1.0, accuracy: 0.0001)

        // Unity detent snaps near 0 dB
        XCTAssertEqual(OutputGain.db(fromSliderPosition: OutputGain.unitySliderPosition + 0.003), 0.0)

        // 1 dB stepping across boundaries
        XCTAssertEqual(OutputGain.stepUp(from: -.infinity), -60.0)
        XCTAssertTrue(OutputGain.isMuted(OutputGain.stepDown(from: -60.0)))
        XCTAssertTrue(OutputGain.isMuted(OutputGain.stepDown(from: -.infinity)))
        XCTAssertEqual(OutputGain.stepUp(from: -1.0), 0.0)
        XCTAssertEqual(OutputGain.stepUp(from: 0.0), 1.0)
        XCTAssertEqual(OutputGain.stepUp(from: 11.5), 12.0)
        XCTAssertEqual(OutputGain.stepUp(from: 12.0), 12.0)
        XCTAssertEqual(OutputGain.stepDown(from: 1.0), 0.0)

        // Storage never persists mute and safely decodes legacy/corrupt values to unity (0 dB)
        XCTAssertNil(OutputGain.encodeForStorage(-.infinity))
        XCTAssertEqual(OutputGain.decodeFromStorage(-1000.0), 0.0)
        XCTAssertEqual(OutputGain.decodeFromStorage(-.infinity), 0.0)
        XCTAssertEqual(OutputGain.decodeFromStorage(.nan), 0.0)
        XCTAssertEqual(OutputGain.decodeFromStorage(OutputGain.encodeForStorage(6.5)!), 6.5, accuracy: 0.001)

        // Formatting
        XCTAssertEqual(OutputGain.formattedDB(-.infinity), "-∞ dB")
        XCTAssertEqual(OutputGain.formattedDB(0.0), "0.0 dB")
        XCTAssertEqual(OutputGain.formattedDB(6.0), "+6.0 dB")
        XCTAssertEqual(OutputGain.formattedDB(-3.5), "-3.5 dB")

        XCTAssertNil(OutputGain.compactBadge(-.infinity))
        XCTAssertNil(OutputGain.compactBadge(0.0))
        XCTAssertEqual(OutputGain.compactBadge(6.0), "+6 dB")
        XCTAssertEqual(OutputGain.compactBadge(3.5), "+3.5 dB")
        XCTAssertEqual(OutputGain.compactBadge(-6.0), "-6 dB")
    }

    @MainActor
    func testOutputGainLiveUpdateIsolationPersistenceAndDiagnostics() async throws {
        let tempDir = makeStateDirectory()

        let inputDev = AudioDevice(deviceID: 1, name: "Guitar In", uid: "in-1", inputChannels: 2, outputChannels: 0, sampleRate: 48000, isMultiOutput: false)
        let outputDev = AudioDevice(deviceID: 2, name: "Headphones", uid: "out-1", inputChannels: 0, outputChannels: 2, sampleRate: 48000, isMultiOutput: false)
        let hw = MockAudioHardware(devices: [inputDev, outputDev], defaultInputID: 1, defaultOutputID: 2)
        let backend = MockAudioBackend()
        backend.componentAvailable = true
        backend.returnsStandInUnit = true
        let defaults = makeIsolatedDefaults()

        let manager = AudioEngineManager(
            hardware: hw,
            backend: backend,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: defaults,
            stateDirectoryURL: tempDir
        )
        XCTAssertEqual(manager.outputGainModel.gainDB, 0.0)
        XCTAssertTrue(manager.outputGainModel.canIncrease)
        XCTAssertTrue(manager.outputGainModel.canDecrease)

        manager.activate()
        await waitUntil { manager.activeUnit != nil }
        XCTAssertEqual(backend.lastPreparedOutputGain, 0.0)

        manager.startEngine()
        await waitUntil { manager.isRunning }
        let initialConfigures = backend.configureCount
        XCTAssertEqual(backend.lastConfiguredOutputGain, 0.0)

        // Gain updates must NOT emit AudioEngineManager.objectWillChange (avoids redrawing ContentView/AU editor)
        var managerInvalidations = 0
        let cancellable = manager.objectWillChange.sink { _ in
            managerInvalidations += 1
        }
        defer { cancellable.cancel() }

        // Dragging with persist: false updates live DSP without touching UserDefaults or reconfiguring engine
        manager.outputGainModel.setGainDB(4.5, persist: false)
        await waitUntil { backend.appliedOutputGains.last == 4.5 }
        XCTAssertNil(defaults.object(forKey: OutputGainModel.storageKey))
        XCTAssertEqual(backend.configureCount, initialConfigures)
        XCTAssertEqual(managerInvalidations, 0)

        // Stepping and clamping persist immediately without invalidating AudioEngineManager
        manager.outputGainModel.increase()
        XCTAssertEqual(manager.outputGainModel.gainDB, 5.5, accuracy: 0.001)
        manager.outputGainModel.setGainDB(30.0)
        XCTAssertEqual(manager.outputGainModel.gainDB, 12.0, accuracy: 0.001)
        XCTAssertFalse(manager.outputGainModel.canIncrease)
        XCTAssertEqual(managerInvalidations, 0)

        // Diagnostics includes formatted output gain
        XCTAssertTrue(manager.buildDiagnosticsReport().contains("Output Gain: +12.0 dB"))

        // Save 6.5 dB, then mute (-∞): relaunch must restore last non-muted level (6.5 dB), never silent
        manager.outputGainModel.setGainDB(6.5, persist: true)
        manager.outputGainModel.setGainDB(-.infinity, persist: true)
        XCTAssertFalse(manager.outputGainModel.canDecrease)
        XCTAssertTrue(manager.outputGainModel.canIncrease)
        await waitUntil { backend.appliedOutputGains.last == -.infinity }
        manager.stopEngineSynchronouslyForTermination()

        let backend2 = MockAudioBackend()
        backend2.componentAvailable = true
        backend2.returnsStandInUnit = true
        let restored = AudioEngineManager(
            hardware: hw,
            backend: backend2,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: defaults,
            stateDirectoryURL: tempDir
        )
        XCTAssertEqual(restored.outputGainModel.gainDB, 6.5, accuracy: 0.001)

        restored.activate()
        await waitUntil { restored.activeUnit != nil }
        XCTAssertEqual(backend2.lastPreparedOutputGain, 6.5)

        restored.startEngine()
        await waitUntil { restored.isRunning }
        XCTAssertEqual(backend2.lastConfiguredOutputGain, 6.5)

        restored.outputGainModel.reset()
        XCTAssertEqual(restored.outputGainModel.gainDB, 0.0)
        restored.stopEngineSynchronouslyForTermination()
    }

    @MainActor
    func testOutputGainChangedDuringPluginLoadIsNotOverwritten() async throws {
        let tempDir = makeStateDirectory()

        let inputDev = AudioDevice(deviceID: 1, name: "Guitar In", uid: "in-1", inputChannels: 2, outputChannels: 0, sampleRate: 48000, isMultiOutput: false)
        let outputDev = AudioDevice(deviceID: 2, name: "Headphones", uid: "out-1", inputChannels: 0, outputChannels: 2, sampleRate: 48000, isMultiOutput: false)
        let hw = MockAudioHardware(devices: [inputDev, outputDev], defaultInputID: 1, defaultOutputID: 2)
        let backend = MockAudioBackend()
        backend.componentAvailable = true
        backend.returnsStandInUnit = true
        let loadGate = DispatchGroup()
        loadGate.enter()
        backend.pluginLoadGate = loadGate
        let defaults = makeIsolatedDefaults()

        let manager = AudioEngineManager(
            hardware: hw,
            backend: backend,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: defaults,
            stateDirectoryURL: tempDir
        )

        // Start engine while plugin has not loaded yet; plugin instantiation blocks on loadGate
        manager.startEngine()
        await waitUntil { backend.isInstantiatingPlugin }

        // User drags gain to +8.0 dB while plugin is still loading
        manager.outputGainModel.setGainDB(8.0)

        // Release plugin load and verify the live engine starts with +8.0 dB (not stale 0.0 dB)
        loadGate.leave()
        await waitUntil { manager.isRunning }

        XCTAssertEqual(backend.lastConfiguredOutputGain, 8.0)
        manager.stopEngineSynchronouslyForTermination()
    }

    func testLiveAudioBackendSetOutputGainBeforeGraphExistsIsSafeNoOp() {
        let backend = LiveAudioBackend()
        backend.setOutputGainDB(6.0)
        backend.setOutputGainDB(-.infinity)
        backend.setOutputGainDB(0.0)
        backend.stopAll()
    }

    func testRampedGainAudioUnitSmoothedGainZeroLatencyAndClickFreeMute() throws {
        let sampleRate = 48000.0
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2))
        let gainPair = try XCTUnwrap(RampedGainAudioUnit.makeNode(initialGainDB: 0.0))
        let gainNode = gainPair.node
        let gainUnit = gainPair.unit

        XCTAssertEqual(gainUnit.latency, 0.0)
        XCTAssertEqual(gainUnit.tailTime, 0.0)

        let engine = AVAudioEngine()
        let dcValue: Float = 0.25
        let src = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            for ch in 0..<abl.count {
                if let ptr = abl[ch].mData?.assumingMemoryBound(to: Float.self) {
                    for i in 0..<Int(frameCount) {
                        ptr[i] = dcValue
                    }
                }
            }
            return noErr
        }

        engine.attach(src)
        engine.attach(gainNode)
        engine.connect(src, to: gainNode, format: format)
        engine.connect(gainNode, to: engine.mainMixerNode, format: format)
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: format)

        let blockFrames: AVAudioFrameCount = 256
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: blockFrames)
        try engine.start()
        defer { engine.stop() }

        let outBuf = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: blockFrames))

        func renderBlocks(_ count: Int) throws -> (left: [Float], right: [Float]) {
            var left: [Float] = []
            var right: [Float] = []
            left.reserveCapacity(count * Int(blockFrames))
            right.reserveCapacity(count * Int(blockFrames))
            for _ in 0..<count {
                let status = try engine.renderOffline(blockFrames, to: outBuf)
                XCTAssertEqual(status, .success)
                let data = try XCTUnwrap(outBuf.floatChannelData)
                let n = Int(outBuf.frameLength)
                left.append(contentsOf: UnsafeBufferPointer(start: data[0], count: n))
                right.append(contentsOf: UnsafeBufferPointer(start: data[1], count: n))
            }
            return (left, right)
        }

        // 1. Unity steady-state
        let unity = try renderBlocks(2)
        XCTAssertEqual(unity.left.last!, dcValue, accuracy: 0.001)
        XCTAssertEqual(unity.right.last!, dcValue, accuracy: 0.001)

        // 2. Step to +12 dB: verify smooth per-sample ramp (no click) and accurate final level
        gainUnit.setGainDB(12.0)
        let boosted = try renderBlocks(12) // 3072 frames (~64 ms)
        var maxBoostDelta: Float = 0.0
        var prev = unity.left.last!
        for s in boosted.left {
            maxBoostDelta = max(maxBoostDelta, abs(s - prev))
            prev = s
        }
        // Instant step would jump ~0.745 in 1 sample; smoothed 5 ms ramp stays well under 0.01/sample
        XCTAssertLessThan(maxBoostDelta, 0.01)
        let expectedBoosted = dcValue * OutputGain.linearGain(for: 12.0)
        XCTAssertEqual(boosted.left.last!, expectedBoosted, accuracy: 0.005)
        XCTAssertEqual(boosted.right.last!, expectedBoosted, accuracy: 0.005)

        // 3. Step to mute (-∞): verify smooth per-sample ramp (no mute click) and exact 0.0 silence
        gainUnit.setGainDB(-.infinity)
        let muted = try renderBlocks(24) // 6144 frames (~128 ms)
        var maxMuteDelta: Float = 0.0
        prev = boosted.left.last!
        for s in muted.left {
            maxMuteDelta = max(maxMuteDelta, abs(s - prev))
            prev = s
        }
        XCTAssertLessThan(maxMuteDelta, 0.01)
        XCTAssertEqual(muted.left.last!, 0.0, accuracy: 1e-6)
        XCTAssertEqual(muted.right.last!, 0.0, accuracy: 1e-6)
    }

    // MARK: - Input Gain

    func testInputGainMathFormattingAndCalibration() {
        XCTAssertEqual(InputGain.clamp(-40.0), -24.0)
        XCTAssertEqual(InputGain.clamp(40.0), 24.0)
        XCTAssertEqual(InputGain.clamp(.nan), 0.0)
        XCTAssertEqual(InputGain.clamp(0.03), 0.0)
        XCTAssertTrue(InputGain.isUnity(0.0))
        XCTAssertTrue(InputGain.isBoosted(1.0))
        XCTAssertFalse(InputGain.isBoosted(-1.0))

        // Linear gain with independent mute
        XCTAssertEqual(InputGain.linearGain(for: 6.0, isMuted: true), 0.0)
        XCTAssertEqual(InputGain.linearGain(for: 0.0, isMuted: false), 1.0)
        XCTAssertEqual(InputGain.linearGain(for: 6.0, isMuted: false), powf(10.0, 6.0 / 20.0), accuracy: 1e-4)
        XCTAssertEqual(InputGain.linearGain(for: -12.0, isMuted: false), powf(10.0, -12.0 / 20.0), accuracy: 1e-4)

        // Symmetric slider mapping with center detent at 0.50
        XCTAssertEqual(InputGain.sliderPosition(for: -24.0), 0.0, accuracy: 1e-6)
        XCTAssertEqual(InputGain.sliderPosition(for: 0.0), 0.5, accuracy: 1e-6)
        XCTAssertEqual(InputGain.sliderPosition(for: 24.0), 1.0, accuracy: 1e-6)
        XCTAssertEqual(InputGain.db(fromSliderPosition: 0.505), 0.0)
        XCTAssertEqual(InputGain.db(fromSliderPosition: 0.0), -24.0)
        XCTAssertEqual(InputGain.db(fromSliderPosition: 1.0), 24.0)
        XCTAssertEqual(InputGain.db(fromSliderPosition: InputGain.sliderPosition(for: 9.5)), 9.5, accuracy: 0.1)

        // Stepping
        XCTAssertEqual(InputGain.stepUp(from: 24.0), 24.0)
        XCTAssertEqual(InputGain.stepDown(from: -24.0), -24.0)
        XCTAssertEqual(InputGain.stepUp(from: -1.0), 0.0)
        XCTAssertEqual(InputGain.stepDown(from: 1.0), 0.0)

        // Storage round-trip and corrupt fallback
        XCTAssertEqual(InputGain.decodeFromStorage(.nan), 0.0)
        XCTAssertEqual(InputGain.decodeFromStorage(-.infinity), 0.0)
        XCTAssertEqual(InputGain.decodeFromStorage(InputGain.encodeForStorage(-7.5)), -7.5, accuracy: 0.001)

        // Formatting
        XCTAssertEqual(InputGain.formattedDB(0.0), "0.0 dB")
        XCTAssertEqual(InputGain.formattedDB(6.0), "+6.0 dB")
        XCTAssertEqual(InputGain.formattedDB(-3.5), "-3.5 dB")
        XCTAssertNil(InputGain.compactBadge(0.0))
        XCTAssertEqual(InputGain.compactBadge(6.0), "+6 dB")
        XCTAssertEqual(InputGain.compactBadge(-3.5), "-3.5 dB")

        // Calibration evaluation
        XCTAssertEqual(InputGain.evaluateCalibration(rawPeakAmplitude: 0.0), .tooQuiet)
        XCTAssertEqual(InputGain.evaluateCalibration(rawPeakAmplitude: powf(10.0, -55.0 / 20.0)), .tooQuiet)
        XCTAssertEqual(InputGain.evaluateCalibration(rawPeakAmplitude: 0.995), .hardwareClipped)
        if case .success(let rec, let peakDB) = InputGain.evaluateCalibration(rawPeakAmplitude: powf(10.0, -20.0 / 20.0)) {
            XCTAssertEqual(peakDB, -20.0, accuracy: 0.1)
            XCTAssertEqual(rec, 8.0, accuracy: 0.1)
        } else {
            XCTFail("Expected calibration success for -20 dBFS raw peak")
        }
    }

    @MainActor
    func testInputGainModelPersistenceMuteIndependenceSlotsAndCalibration() {
        let defaults = makeIsolatedDefaults()
        let model = InputGainModel(userDefaults: defaults)

        XCTAssertEqual(model.gainDB, 0.0)
        XCTAssertFalse(model.isMuted)
        XCTAssertEqual(model.slots.count, 3)

        // Independent mute: changing gain while muted must NOT unmute
        model.setGainDB(5.0, persist: true)
        model.setMuted(true)
        model.increase()
        XCTAssertTrue(model.isMuted)
        XCTAssertEqual(model.gainDB, 6.0, accuracy: 0.001)
        model.decrease()
        XCTAssertTrue(model.isMuted)
        XCTAssertEqual(model.gainDB, 5.0, accuracy: 0.001)
        model.reset()
        XCTAssertTrue(model.isMuted)
        XCTAssertEqual(model.gainDB, 0.0, accuracy: 0.001)

        // Save, rename, apply, and clear Guitar Slots
        model.setGainDB(6.5, persist: true)
        model.renameSlot(0, to: "Strat Bridge")
        model.saveCurrentGain(toSlot: 0)
        XCTAssertEqual(model.activeSlotID, 0)

        model.setGainDB(-4.0, persist: true)
        model.renameSlot(1, to: "EMG Active")
        model.saveCurrentGain(toSlot: 1)
        XCTAssertEqual(model.activeSlotID, 1)

        // Reload: persisted gain and slots survive; mute NEVER persists
        let reloaded = InputGainModel(userDefaults: defaults)
        XCTAssertFalse(reloaded.isMuted)
        XCTAssertEqual(reloaded.gainDB, -4.0, accuracy: 0.001)
        XCTAssertEqual(reloaded.slots[0].name, "Strat Bridge")
        XCTAssertEqual(reloaded.slots[0].gainDB ?? 0, 6.5, accuracy: 0.001)
        XCTAssertEqual(reloaded.slots[1].name, "EMG Active")
        reloaded.applySlot(0)
        XCTAssertEqual(reloaded.gainDB, 6.5, accuracy: 0.001)
        reloaded.clearSlot(0)
        XCTAssertNil(reloaded.slots[0].gainDB)

        // Calibration works silently while muted
        reloaded.setMuted(true)
        reloaded.beginCalibration(durationSeconds: 3)
        XCTAssertTrue(reloaded.isCalibrating)
        reloaded.recordCalibrationSample(rawPeak: powf(10.0, -18.0 / 20.0))
        reloaded.finishCalibration()
        XCTAssertTrue(reloaded.isMuted)
        XCTAssertEqual(reloaded.gainDB, 6.0, accuracy: 0.1)
        if case .succeeded = reloaded.calibrationState {} else {
            XCTFail("Expected calibration succeeded state")
        }

        // Too quiet failure
        reloaded.beginCalibration(durationSeconds: 3)
        reloaded.recordCalibrationSample(rawPeak: 0.0001)
        reloaded.finishCalibration()
        if case .failed(let msg) = reloaded.calibrationState {
            XCTAssertTrue(msg.contains("No signal"))
        } else {
            XCTFail("Expected too-quiet failure")
        }

        // Hardware clip failure
        reloaded.beginCalibration(durationSeconds: 3)
        reloaded.recordCalibrationSample(rawPeak: 0.995)
        reloaded.finishCalibration()
        if case .failed(let msg) = reloaded.calibrationState {
            XCTAssertTrue(msg.contains("Interface clipped"))
        } else {
            XCTFail("Expected hardware clip failure")
        }

        reloaded.beginCalibration(durationSeconds: 3)
        reloaded.cancelCalibration()
        XCTAssertEqual(reloaded.calibrationState, .idle)
    }

    @MainActor
    func testInputGainLiveUpdateIsolationPersistenceAndDiagnostics() async throws {
        let tempDir = makeStateDirectory()

        let inputDev = AudioDevice(deviceID: 1, name: "Guitar In", uid: "in-1", inputChannels: 2, outputChannels: 0, sampleRate: 48000, isMultiOutput: false)
        let outputDev = AudioDevice(deviceID: 2, name: "Headphones", uid: "out-1", inputChannels: 0, outputChannels: 2, sampleRate: 48000, isMultiOutput: false)
        let hw = MockAudioHardware(devices: [inputDev, outputDev], defaultInputID: 1, defaultOutputID: 2)
        let backend = MockAudioBackend()
        backend.componentAvailable = true
        backend.returnsStandInUnit = true
        let defaults = makeIsolatedDefaults()

        let manager = AudioEngineManager(
            hardware: hw,
            backend: backend,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: defaults,
            stateDirectoryURL: tempDir
        )
        manager.activate()
        await waitUntil { manager.activeUnit != nil }
        XCTAssertEqual(backend.lastPreparedInputGain, 0.0)
        XCTAssertEqual(backend.lastPreparedInputMuted, false)

        manager.startEngine()
        await waitUntil { manager.isRunning }
        let initialConfigures = backend.configureCount

        var managerInvalidations = 0
        let cancellable = manager.objectWillChange.sink { _ in
            managerInvalidations += 1
        }
        defer { cancellable.cancel() }

        manager.inputGainModel.setGainDB(7.5, persist: false)
        await waitUntil { backend.appliedInputGains.last?.0 == 7.5 && backend.appliedInputGains.last?.1 == false }
        XCTAssertNil(defaults.object(forKey: InputGainModel.storageKey))
        XCTAssertEqual(backend.configureCount, initialConfigures)
        XCTAssertEqual(managerInvalidations, 0)

        manager.inputGainModel.setMuted(true)
        await waitUntil { backend.appliedInputGains.last?.0 == 7.5 && backend.appliedInputGains.last?.1 == true }
        XCTAssertTrue(manager.buildDiagnosticsReport().contains("Input Gain: +7.5 dB (Muted)"))
        XCTAssertEqual(managerInvalidations, 0)

        manager.inputGainModel.persistCurrentGain()
        manager.stopEngineSynchronouslyForTermination()

        // Relaunch restores gain (+7.5 dB) and unmuted state
        let backend2 = MockAudioBackend()
        backend2.componentAvailable = true
        backend2.returnsStandInUnit = true
        let restored = AudioEngineManager(
            hardware: hw,
            backend: backend2,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: defaults,
            stateDirectoryURL: tempDir
        )
        XCTAssertEqual(restored.inputGainModel.gainDB, 7.5, accuracy: 0.001)
        XCTAssertFalse(restored.inputGainModel.isMuted)
        restored.stopEngineSynchronouslyForTermination()

        // Changing input gain while plugin loads is not overwritten by stale initial value
        let loadGate = DispatchGroup()
        loadGate.enter()
        let backend3 = MockAudioBackend()
        backend3.componentAvailable = true
        backend3.returnsStandInUnit = true
        backend3.pluginLoadGate = loadGate
        let manager3 = AudioEngineManager(
            hardware: hw,
            backend: backend3,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: makeIsolatedDefaults(),
            stateDirectoryURL: tempDir
        )
        manager3.startEngine()
        await waitUntil { backend3.isInstantiatingPlugin }
        manager3.inputGainModel.setGainDB(-9.0)
        manager3.inputGainModel.setMuted(true)
        loadGate.leave()
        await waitUntil { manager3.isRunning }
        XCTAssertEqual(backend3.lastConfiguredInputGain, -9.0)
        XCTAssertEqual(backend3.lastConfiguredInputMuted, true)
        manager3.stopEngineSynchronouslyForTermination()
    }

    func testLiveAudioBackendSetInputGainBeforeGraphExistsIsSafeNoOp() {
        let backend = LiveAudioBackend()
        backend.setInputGain(gainDB: 6.0, isMuted: false)
        backend.setInputGain(gainDB: 0.0, isMuted: true)
        backend.stopAll()
    }

    func testInputGainAudioUnitOfflineRampMuteAndPrePostMetering() throws {
        let sampleRate = 48000.0
        let format = try XCTUnwrap(AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: false
        ))
        let ringBuffer = AudioRingBuffer(capacity: 1024)
        let pair = try XCTUnwrap(InputGainAudioUnit.makeNode(initialGainDB: 0.0, isMuted: false, ringBuffer: ringBuffer))
        let gainNode = pair.node
        let gainUnit = pair.unit

        XCTAssertEqual(gainUnit.latency, 0.0)
        XCTAssertEqual(gainUnit.tailTime, 0.0)
        XCTAssertTrue(gainUnit.canProcessInPlace)

        let engine = AVAudioEngine()
        let dcValue: Float = 0.1
        let src = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            if let ptr = abl.first?.mData?.assumingMemoryBound(to: Float.self) {
                for i in 0..<Int(frameCount) {
                    ptr[i] = dcValue
                }
            }
            return noErr
        }

        engine.attach(src)
        engine.attach(gainNode)
        engine.connect(src, to: gainNode, format: format)
        engine.connect(gainNode, to: engine.mainMixerNode, format: format)
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: format)

        let blockFrames: AVAudioFrameCount = 256
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: blockFrames)
        try engine.start()
        defer { engine.stop() }

        let outBuf = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: blockFrames))

        func renderBlocks(_ count: Int) throws -> [Float] {
            var samples: [Float] = []
            samples.reserveCapacity(count * Int(blockFrames))
            for _ in 0..<count {
                let status = try engine.renderOffline(blockFrames, to: outBuf)
                XCTAssertEqual(status, .success)
                let data = try XCTUnwrap(outBuf.floatChannelData)
                samples.append(contentsOf: UnsafeBufferPointer(start: data[0], count: Int(outBuf.frameLength)))
            }
            return samples
        }

        let unity = try renderBlocks(2)
        XCTAssertEqual(unity.last!, dcValue, accuracy: 0.001)

        // Boost +12 dB: smooth per-sample ramp, accurate steady state
        gainUnit.setGain(db: 12.0, isMuted: false)
        let boosted = try renderBlocks(12)
        var maxDelta: Float = 0.0
        var prev = unity.last!
        for s in boosted {
            maxDelta = max(maxDelta, abs(s - prev))
            prev = s
        }
        XCTAssertLessThan(maxDelta, 0.01)
        let expectedBoosted = dcValue * InputGain.linearGain(for: 12.0)
        XCTAssertEqual(boosted.last!, expectedBoosted, accuracy: 0.005)

        // Independent mute: ramps to 0.0 while rawPeak stays at pre-gain dcValue (0.1)
        _ = ringBuffer.consumeInputMetricsWithRawPeak()
        gainUnit.setGain(db: 12.0, isMuted: true)
        let muted = try renderBlocks(24)
        XCTAssertEqual(muted.last!, 0.0, accuracy: 1e-6)
        _ = ringBuffer.consumeInputMetricsWithRawPeak()
        _ = try renderBlocks(1)
        let postMuteMetrics = ringBuffer.consumeInputMetricsWithRawPeak()
        XCTAssertEqual(postMuteMetrics.rms, 0.0, accuracy: 1e-6)
        XCTAssertEqual(postMuteMetrics.peak, 0.0, accuracy: 1e-6)
        XCTAssertEqual(postMuteMetrics.rawPeak, dcValue, accuracy: 0.001)
    }

    @MainActor
    func testAudioMeterModelHardwareClipAndPeakHoldDecay() {
        let meter = AudioMeterModel()
        let hotRaw: Float = 0.995
        let attenuatedPost: Float = 0.25

        meter.update(inputRMS: 0.1, inputPeak: attenuatedPost, rawInputPeak: hotRaw, outputRMS: 0.0, outputPeak: 0.0)
        XCTAssertTrue(meter.inputHardwareClipped)
        XCTAssertFalse(meter.inputClipped)
        XCTAssertEqual(meter.inputPeakHoldDB, AudioMeterModel.linearToDB(attenuatedPost), accuracy: 0.2)

        meter.clearInputClip()
        XCTAssertFalse(meter.inputHardwareClipped)
        XCTAssertFalse(meter.inputClipped)

        // Hold persists for 45 ticks then decays below initial peak
        let initialHold = meter.inputPeakHoldDB
        for _ in 0..<45 {
            meter.update(inputRMS: 0.0, inputPeak: 0.0, rawInputPeak: 0.0, outputRMS: 0.0, outputPeak: 0.0)
        }
        XCTAssertEqual(meter.inputPeakHoldDB, initialHold, accuracy: 0.2)

        for _ in 0..<10 {
            meter.update(inputRMS: 0.0, inputPeak: 0.0, rawInputPeak: 0.0, outputRMS: 0.0, outputPeak: 0.0)
        }
        XCTAssertLessThan(meter.inputPeakHoldDB, initialHold - 5.0)
    }

    func testInputChannelSelectAudioUnitOfflineMultiChannelExtractionAndMetering() throws {
        let sampleRate = 48000.0
        let monoFormat = try XCTUnwrap(AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: false
        ))
        let blockFrames: AVAudioFrameCount = 256

        let cases: [(channels: UInt32, pick: Int)] = [
            (1, 0),
            (2, 1),
            (4, 2),
            (8, 5),
            (4, 9), // Out-of-range channel -> silence + zero metrics
        ]

        for testCase in cases {
            let inputFormat: AVAudioFormat
            if testCase.channels <= 2 {
                inputFormat = try XCTUnwrap(AVAudioFormat(
                    commonFormat: .pcmFormatFloat32,
                    sampleRate: sampleRate,
                    channels: testCase.channels,
                    interleaved: false
                ))
            } else {
                let layout = try XCTUnwrap(AVAudioChannelLayout(
                    layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | testCase.channels
                ))
                inputFormat = AVAudioFormat(
                    commonFormat: .pcmFormatFloat32,
                    sampleRate: sampleRate,
                    interleaved: false,
                    channelLayout: layout
                )
            }

            let ringBuffer = AudioRingBuffer(capacity: 1024)
            let pair = try InputChannelSelectAudioUnit.makeNode(
                inputFormat: inputFormat,
                monoFormat: monoFormat,
                inputChannel: testCase.pick,
                ringBuffer: ringBuffer
            )
            XCTAssertEqual(pair.unit.latency, 0.0)
            XCTAssertEqual(pair.unit.tailTime, 0.0)
            XCTAssertFalse(pair.unit.canProcessInPlace)

            let engine = AVAudioEngine()
            let src = AVAudioSourceNode(format: inputFormat) { _, _, frameCount, audioBufferList -> OSStatus in
                let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
                for ch in 0..<abl.count {
                    guard let ptr = abl[ch].mData?.assumingMemoryBound(to: Float.self) else { continue }
                    let value = Float(ch + 1) * 0.1
                    for i in 0..<Int(frameCount) {
                        ptr[i] = value
                    }
                }
                return noErr
            }

            engine.attach(src)
            engine.attach(pair.node)
            engine.connect(src, to: pair.node, format: inputFormat)
            engine.connect(pair.node, to: engine.outputNode, format: monoFormat)

            try engine.enableManualRenderingMode(.offline, format: monoFormat, maximumFrameCount: blockFrames)
            try engine.start()
            defer { engine.stop() }

            let outBuf = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: blockFrames))
            let status = try engine.renderOffline(blockFrames, to: outBuf)
            XCTAssertEqual(status, .success)

            let outData = try XCTUnwrap(outBuf.floatChannelData?[0])
            let expected: Float = testCase.pick < Int(testCase.channels) ? Float(testCase.pick + 1) * 0.1 : 0.0
            for i in 0..<Int(outBuf.frameLength) {
                XCTAssertEqual(outData[i], expected, accuracy: 1e-5, "channels=\(testCase.channels) pick=\(testCase.pick) frame=\(i)")
            }

            let metrics = ringBuffer.consumeInputMetricsWithRawPeak()
            XCTAssertEqual(metrics.rms, expected, accuracy: 1e-4)
            XCTAssertEqual(metrics.peak, expected, accuracy: 1e-4)
        }
    }

    func testAudioTransportModeCanAttemptDirectAndLatencyMath() {
        XCTAssertTrue(AudioTransportMode.canAttemptDirect(
            inputDeviceID: 10,
            targetOutputDeviceID: 10,
            isMultiOutput: false,
            captureSampleRate: 48000,
            targetSampleRate: 48000
        ))
        XCTAssertFalse(AudioTransportMode.canAttemptDirect(
            inputDeviceID: 10,
            targetOutputDeviceID: 20,
            isMultiOutput: false,
            captureSampleRate: 48000,
            targetSampleRate: 48000
        ))
        XCTAssertFalse(AudioTransportMode.canAttemptDirect(
            inputDeviceID: 10,
            targetOutputDeviceID: 10,
            isMultiOutput: true,
            captureSampleRate: 48000,
            targetSampleRate: 48000
        ))
        XCTAssertFalse(AudioTransportMode.canAttemptDirect(
            inputDeviceID: 10,
            targetOutputDeviceID: 10,
            isMultiOutput: false,
            captureSampleRate: 44100,
            targetSampleRate: 48000
        ))

        let direct = AudioTransportMode.estimatedRoundTripLatencyMs(
            inputLatencyFrames: 64,
            outputLatencyFrames: 64,
            bufferSize: 128,
            sampleRate: 48000,
            transportMode: .direct,
            pluginLatencySeconds: 0.002
        )
        let buffered = AudioTransportMode.estimatedRoundTripLatencyMs(
            inputLatencyFrames: 64,
            outputLatencyFrames: 64,
            bufferSize: 128,
            sampleRate: 48000,
            transportMode: .buffered(fallbackReason: nil),
            pluginLatencySeconds: 0.002
        )

        let expectedRingMs = (512.0 / 48000.0) * 1000.0
        XCTAssertEqual(direct.pluginMs, 2.0, accuracy: 1e-6)
        XCTAssertEqual(buffered.pluginMs, 2.0, accuracy: 1e-6)
        XCTAssertEqual(buffered.totalMs - direct.totalMs, expectedRingMs, accuracy: 1e-4)
        XCTAssertEqual(AudioTransportMode.direct.badgeText, "Direct")
        XCTAssertEqual(AudioTransportMode.buffered(fallbackReason: nil).badgeText, "Buffered")
    }

    @MainActor
    func testEngineUsesDirectModeForSameDeviceAndBufferedForDifferentDevices() async {
        let iface = AudioDevice(deviceID: 10, name: "Scarlett", uid: "scarlett-uid", inputChannels: 4, outputChannels: 4, sampleRate: 48000)
        let phones = AudioDevice(deviceID: 20, name: "Headphones", uid: "hp-uid", inputChannels: 0, outputChannels: 2, sampleRate: 48000)
        let multiOut = AudioDevice(deviceID: 30, name: "Multi-Output", uid: "~:AMS2_StackedOutput:1", inputChannels: 0, outputChannels: 2, sampleRate: 48000, isMultiOutput: true)

        let hardware = MockAudioHardware(devices: [iface, phones, multiOut], defaultInputID: 10, defaultOutputID: 10)
        let backend = MockAudioBackend()
        let defaults = makeIsolatedDefaults()
        let manager = AudioEngineManager(hardware: hardware, backend: backend, microphonePermission: MockMicrophonePermission(), userDefaults: defaults, stateDirectoryURL: makeStateDirectory())

        // 1. Same physical device -> Direct mode
        manager.startEngine()
        await waitUntil { manager.isRunning && backend.configureCount >= 1 }
        XCTAssertTrue(manager.isRunning)
        XCTAssertEqual(backend.lastPreferDirectMode, true)
        XCTAssertEqual(manager.activeTransportMode, .direct)
        XCTAssertTrue(manager.buildDiagnosticsReport().contains("Direct"))
        let directLatency = try! XCTUnwrap(manager.estimatedRoundTripLatencyMs)

        // 2. Different output device -> Buffered mode (higher latency by ring buffer)
        manager.selectedOutputDevice = phones
        await waitUntil { manager.isRunning && backend.configureCount >= 2 }
        XCTAssertTrue(manager.isRunning)
        XCTAssertEqual(backend.lastPreferDirectMode, false)
        XCTAssertEqual(manager.activeTransportMode, .buffered(fallbackReason: nil))
        let bufferedLatency = try! XCTUnwrap(manager.estimatedRoundTripLatencyMs)
        XCTAssertEqual(bufferedLatency - directLatency, (512.0 / 48000.0) * 1000.0, accuracy: 0.01)

        // 3. Multi-output device -> Buffered mode
        manager.selectedOutputDevice = multiOut
        await waitUntil { manager.isRunning && backend.configureCount >= 3 }
        XCTAssertTrue(manager.isRunning)
        XCTAssertEqual(backend.lastPreferDirectMode, false)
        XCTAssertEqual(manager.activeTransportMode, .buffered(fallbackReason: nil))

        // 4. Same device with direct-mode failure -> Fallback to Buffered with reason
        backend.simulatedFallbackReason = "Unsupported format"
        manager.selectedOutputDevice = iface
        await waitUntil { manager.isRunning && backend.configureCount >= 4 }
        XCTAssertTrue(manager.isRunning)
        XCTAssertEqual(backend.lastPreferDirectMode, true)
        XCTAssertEqual(manager.activeTransportMode, .buffered(fallbackReason: "Unsupported format"))
        XCTAssertTrue(manager.buildDiagnosticsReport().contains("Unsupported format"))
        XCTAssertEqual(try! XCTUnwrap(manager.estimatedRoundTripLatencyMs), bufferedLatency, accuracy: 0.01)

        manager.stopEngine()
        XCTAssertNil(manager.activeTransportMode)
        XCTAssertNil(manager.activeSampleRate)
    }

    @MainActor
    func testBufferSizeChangeReconfiguresAndUpdatesLatency() async {
        let iface = AudioDevice(deviceID: 10, name: "Scarlett", uid: "scarlett-uid", inputChannels: 2, outputChannels: 2, sampleRate: 48000)
        let hardware = MockAudioHardware(devices: [iface], defaultInputID: 10, defaultOutputID: 10)
        hardware.bufferSizes[10] = 128
        let backend = MockAudioBackend()
        let defaults = makeIsolatedDefaults()
        let manager = AudioEngineManager(hardware: hardware, backend: backend, microphonePermission: MockMicrophonePermission(), userDefaults: defaults, stateDirectoryURL: makeStateDirectory())

        manager.startEngine()
        await waitUntil { manager.isRunning }
        XCTAssertTrue(manager.isRunning)
        let latency128 = try! XCTUnwrap(manager.estimatedRoundTripLatencyMs)
        XCTAssertEqual(backend.configureCount, 1)

        manager.selectedBufferSize = 256
        await waitUntil { backend.configureCount >= 2 && manager.isRunning }
        XCTAssertEqual(backend.configureCount, 2)
        XCTAssertTrue(manager.isRunning)
        let latency256 = try! XCTUnwrap(manager.estimatedRoundTripLatencyMs)
        // Direct mode adds 2 * (256 - 128) = 256 frames (~5.33 ms at 48 kHz)
        XCTAssertEqual(latency256 - latency128, (256.0 / 48000.0) * 1000.0, accuracy: 0.01)

        manager.stopEngine()
    }

    @MainActor
    func testEngineConfigurationChangeRecoversWhenEngineStoppedUnexpectedly() async {
        let iface = AudioDevice(deviceID: 10, name: "Scarlett", uid: "scarlett-uid", inputChannels: 2, outputChannels: 2, sampleRate: 48000)
        let hardware = MockAudioHardware(devices: [iface], defaultInputID: 10, defaultOutputID: 10)
        let backend = MockAudioBackend()
        let defaults = makeIsolatedDefaults()
        let manager = AudioEngineManager(hardware: hardware, backend: backend, microphonePermission: MockMicrophonePermission(), userDefaults: defaults, stateDirectoryURL: makeStateDirectory())

        manager.startEngine()
        await waitUntil { manager.isRunning }
        XCTAssertTrue(manager.isRunning)
        XCTAssertEqual(backend.configureCount, 1)

        // Simulate external sample-rate/buffer change stopping the underlying engine while device stays connected.
        backend.setSimulatedEngineRunning(false)
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: nil)

        await waitUntil { backend.configureCount >= 2 && manager.isRunning }
        XCTAssertEqual(backend.configureCount, 2)
        XCTAssertTrue(manager.isRunning)

        // Now simulate device disconnect: must stop safely instead of restarting.
        let countBeforeDisconnect = backend.configureCount
        backend.setSimulatedEngineRunning(false)
        hardware.simulateDeviceListChange([])

        await waitUntil { manager.engineState == .waitingForReconnect("Scarlett") && !backend.isRunning }
        XCTAssertEqual(manager.engineState, .waitingForReconnect("Scarlett"))
        XCTAssertEqual(backend.configureCount, countBeforeDisconnect)
        XCTAssertNil(manager.activeTransportMode)
    }

    // MARK: - Startup Settings & Auto-Start Engine Tests

    @MainActor
    func testAutoStartEngineStartsAutomaticallyWhenPluginLoads() async {
        let iface = AudioDevice(deviceID: 10, name: "Scarlett", uid: "scarlett-uid", inputChannels: 2, outputChannels: 2, sampleRate: 48000)
        let hardware = MockAudioHardware(devices: [iface], defaultInputID: 10, defaultOutputID: 10)
        let backend = MockAudioBackend()
        backend.componentAvailable = true
        backend.returnsStandInUnit = true
        let defaults = makeIsolatedDefaults()
        defaults.set(true, forKey: StartupPreferenceKeys.autoStartEngine)
        defaults.set("scarlett-uid", forKey: "pluck.selectedInputUID")
        defaults.set("scarlett-uid", forKey: "pluck.selectedOutputUID")

        let manager = AudioEngineManager(
            hardware: hardware,
            backend: backend,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: defaults,
            stateDirectoryURL: makeStateDirectory()
        )
        manager.activate()
        await waitUntil { manager.isRunning }

        XCTAssertTrue(manager.isRunning)
        XCTAssertEqual(backend.configureCount, 1)
        XCTAssertTrue(manager.buildDiagnosticsReport().contains("Auto-Start Engine=true"))
    }

    @MainActor
    func testAutoStartEngineOffByDefaultDoesNotStartOnActivate() async {
        let iface = AudioDevice(deviceID: 10, name: "Scarlett", uid: "scarlett-uid", inputChannels: 2, outputChannels: 2, sampleRate: 48000)
        let hardware = MockAudioHardware(devices: [iface], defaultInputID: 10, defaultOutputID: 10)
        let backend = MockAudioBackend()
        backend.componentAvailable = true
        backend.returnsStandInUnit = true
        let defaults = makeIsolatedDefaults()

        let manager = AudioEngineManager(
            hardware: hardware,
            backend: backend,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: defaults,
            stateDirectoryURL: makeStateDirectory()
        )
        manager.activate()
        await waitUntil { manager.loadedPlugin != nil && manager.activeUnit != nil }

        XCTAssertFalse(manager.isRunning)
        XCTAssertEqual(backend.configureCount, 0)
        XCTAssertEqual(manager.engineState, .ready(.helixStadiumNative, stoppedForSwitch: false))
    }

    @MainActor
    func testAutoStartWaitsForSavedDeviceEvenWithBuiltInFallbackAndRestoresChannel() async {
        let builtInMic = AudioDevice(deviceID: 11, name: "MacBook Pro Microphone", uid: "BuiltInMicrophoneDevice", inputChannels: 1, outputChannels: 0, sampleRate: 48000)
        let builtInSpeaker = AudioDevice(deviceID: 12, name: "MacBook Pro Speakers", uid: "BuiltInSpeakerDevice", inputChannels: 0, outputChannels: 2, sampleRate: 48000)
        let usb = AudioDevice(deviceID: 20, name: "Scarlett 2i2", uid: "usb-scarlett", inputChannels: 2, outputChannels: 2, sampleRate: 48000)

        let hardware = MockAudioHardware(devices: [builtInMic, builtInSpeaker], defaultInputID: 11, defaultOutputID: 12)
        let backend = MockAudioBackend()
        backend.componentAvailable = true
        backend.returnsStandInUnit = true
        let defaults = makeIsolatedDefaults()
        defaults.set(true, forKey: StartupPreferenceKeys.autoStartEngine)
        defaults.set(false, forKey: StartupPreferenceKeys.autoReconnectAudio)
        defaults.set("usb-scarlett", forKey: "pluck.selectedInputUID")
        defaults.set("usb-scarlett", forKey: "pluck.selectedOutputUID")
        defaults.set(1, forKey: "pluck.selectedInputChannel")

        let manager = AudioEngineManager(
            hardware: hardware,
            backend: backend,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: defaults,
            stateDirectoryURL: makeStateDirectory()
        )
        manager.activate()
        await waitUntil { manager.engineState == .waitingForSavedDevice }

        XCTAssertFalse(manager.isRunning)
        XCTAssertEqual(backend.configureCount, 0, "Must not start on fallback built-in devices.")
        XCTAssertEqual(manager.engineState, .waitingForSavedDevice)

        // Connecting the saved interface selects it, restores channel #2 (index 1), and auto-starts.
        hardware.simulateDeviceListChange([builtInMic, builtInSpeaker, usb])
        await waitUntil { manager.isRunning }

        XCTAssertEqual(manager.selectedInputDevice?.uid, "usb-scarlett")
        XCTAssertEqual(manager.selectedOutputDevice?.uid, "usb-scarlett")
        XCTAssertEqual(manager.selectedInputChannel, 1)
        XCTAssertEqual(backend.configureCount, 1)
    }

    @MainActor
    func testWaitingForSavedDeviceCancelledByStopOrManualDeviceSelection() async {
        let builtInMic = AudioDevice(deviceID: 11, name: "MacBook Pro Microphone", uid: "BuiltInMicrophoneDevice", inputChannels: 1, outputChannels: 0, sampleRate: 48000)
        let builtInSpeaker = AudioDevice(deviceID: 12, name: "MacBook Pro Speakers", uid: "BuiltInSpeakerDevice", inputChannels: 0, outputChannels: 2, sampleRate: 48000)
        let usb = AudioDevice(deviceID: 20, name: "Scarlett 2i2", uid: "usb-scarlett", inputChannels: 2, outputChannels: 2, sampleRate: 48000)

        // Case 1: Cancelled by manual stopEngine()
        let stopHardware = MockAudioHardware(devices: [builtInMic, builtInSpeaker], defaultInputID: 11, defaultOutputID: 12)
        let stopBackend = MockAudioBackend()
        stopBackend.componentAvailable = true
        stopBackend.returnsStandInUnit = true
        let stopDefaults = makeIsolatedDefaults()
        stopDefaults.set(true, forKey: StartupPreferenceKeys.autoStartEngine)
        stopDefaults.set("usb-scarlett", forKey: "pluck.selectedInputUID")
        stopDefaults.set("usb-scarlett", forKey: "pluck.selectedOutputUID")

        let stopManager = AudioEngineManager(
            hardware: stopHardware,
            backend: stopBackend,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: stopDefaults,
            stateDirectoryURL: makeStateDirectory()
        )
        stopManager.activate()
        await waitUntil { stopManager.engineState == .waitingForSavedDevice }

        stopManager.stopEngine()
        XCTAssertEqual(stopManager.engineState, .ready(.helixStadiumNative, stoppedForSwitch: false))

        stopHardware.simulateDeviceListChange([builtInMic, builtInSpeaker, usb])
        await waitUntil { stopManager.availableDevices.contains(where: { $0.uid == "usb-scarlett" }) }
        XCTAssertFalse(stopManager.isRunning)
        XCTAssertEqual(stopBackend.configureCount, 0)

        // Case 2: Cancelled by manual device selection
        let selectHardware = MockAudioHardware(devices: [builtInMic, builtInSpeaker], defaultInputID: 11, defaultOutputID: 12)
        let selectBackend = MockAudioBackend()
        selectBackend.componentAvailable = true
        selectBackend.returnsStandInUnit = true
        let selectDefaults = makeIsolatedDefaults()
        selectDefaults.set(true, forKey: StartupPreferenceKeys.autoStartEngine)
        selectDefaults.set("usb-scarlett", forKey: "pluck.selectedInputUID")
        selectDefaults.set("usb-scarlett", forKey: "pluck.selectedOutputUID")

        let selectManager = AudioEngineManager(
            hardware: selectHardware,
            backend: selectBackend,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: selectDefaults,
            stateDirectoryURL: makeStateDirectory()
        )
        selectManager.activate()
        await waitUntil { selectManager.engineState == .waitingForSavedDevice }

        selectManager.selectedInputDevice = builtInMic
        XCTAssertEqual(selectManager.engineState, .ready(.helixStadiumNative, stoppedForSwitch: false))

        selectHardware.simulateDeviceListChange([builtInMic, builtInSpeaker, usb])
        await waitUntil { selectManager.availableDevices.contains(where: { $0.uid == "usb-scarlett" }) }
        XCTAssertFalse(selectManager.isRunning)
        XCTAssertEqual(selectBackend.configureCount, 0)
    }

    @MainActor
    func testAutoStartSkippedOnBuiltInFeedbackRisk() async {
        let builtInMic = AudioDevice(deviceID: 11, name: "MacBook Pro Microphone", uid: "BuiltInMicrophoneDevice", inputChannels: 1, outputChannels: 0, sampleRate: 48000)
        let builtInSpeaker = AudioDevice(deviceID: 12, name: "MacBook Pro Speakers", uid: "BuiltInSpeakerDevice", inputChannels: 0, outputChannels: 2, sampleRate: 48000)
        let hardware = MockAudioHardware(devices: [builtInMic, builtInSpeaker], defaultInputID: 11, defaultOutputID: 12)
        let backend = MockAudioBackend()
        backend.componentAvailable = true
        backend.returnsStandInUnit = true
        let defaults = makeIsolatedDefaults()
        defaults.set(true, forKey: StartupPreferenceKeys.autoStartEngine)

        let manager = AudioEngineManager(
            hardware: hardware,
            backend: backend,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: defaults,
            stateDirectoryURL: makeStateDirectory()
        )
        manager.activate()
        await waitUntil {
            if case .autoStartSkipped = manager.engineState { return true }
            return false
        }

        XCTAssertFalse(manager.isRunning)
        XCTAssertEqual(backend.configureCount, 0)
        guard case .autoStartSkipped(let message) = manager.engineState else {
            return XCTFail("Expected autoStartSkipped state, got \(manager.engineState)")
        }
        XCTAssertTrue(message.localizedCaseInsensitiveContains("feedback"))
    }

    @MainActor
    func testPluginSwitchRelaunchSuppressesAutoStartOnce() async {
        let iface = AudioDevice(deviceID: 10, name: "Scarlett", uid: "scarlett-uid", inputChannels: 2, outputChannels: 2, sampleRate: 48000)
        let hardware = MockAudioHardware(devices: [iface], defaultInputID: 10, defaultOutputID: 10)
        let backend = MockAudioBackend()
        backend.componentAvailable = true
        backend.returnsStandInUnit = true
        let defaults = makeIsolatedDefaults()
        defaults.set(true, forKey: StartupPreferenceKeys.autoStartEngine)
        defaults.set("scarlett-uid", forKey: "pluck.selectedInputUID")
        defaults.set("scarlett-uid", forKey: "pluck.selectedOutputUID")

        let firstManager = AudioEngineManager(
            hardware: hardware,
            backend: backend,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: defaults,
            stateDirectoryURL: makeStateDirectory()
        )
        var relaunches = 0
        firstManager.relaunchHandler = { relaunches += 1; return true }
        firstManager.activate()
        await waitUntil { firstManager.isRunning && firstManager.pluginLoadedInProcess == .helixStadiumNative }

        // Switching plugin schedules relaunch and sets one-shot suppression flag.
        firstManager.selectPlugin(.helixNative)
        XCTAssertEqual(relaunches, 1)
        XCTAssertTrue(defaults.bool(forKey: StartupPreferenceKeys.suppressAutoStartOnNextLaunch))

        // Simulated relaunch consumes the flag and stays stopped.
        let relaunchBackend = MockAudioBackend()
        relaunchBackend.componentAvailable = true
        relaunchBackend.returnsStandInUnit = true
        let relaunchedManager = AudioEngineManager(
            hardware: hardware,
            backend: relaunchBackend,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: defaults,
            stateDirectoryURL: makeStateDirectory()
        )
        XCTAssertFalse(defaults.bool(forKey: StartupPreferenceKeys.suppressAutoStartOnNextLaunch))
        relaunchedManager.activate()
        await waitUntil { relaunchedManager.loadedPlugin == .helixNative }

        XCTAssertFalse(relaunchedManager.isRunning)
        XCTAssertEqual(relaunchBackend.configureCount, 0)
        XCTAssertEqual(relaunchedManager.engineState, .ready(.helixNative, stoppedForSwitch: true))

        // Subsequent normal launch auto-starts again.
        let nextBackend = MockAudioBackend()
        nextBackend.componentAvailable = true
        nextBackend.returnsStandInUnit = true
        let nextManager = AudioEngineManager(
            hardware: hardware,
            backend: nextBackend,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: defaults,
            stateDirectoryURL: makeStateDirectory()
        )
        nextManager.activate()
        await waitUntil { nextManager.isRunning }

        XCTAssertTrue(nextManager.isRunning)
        XCTAssertEqual(nextBackend.configureCount, 1)
    }

    @MainActor
    func testAutoStartIsLaunchOnlyAndDoesNotRestartAfterMidSessionDisconnect() async {
        let usb = AudioDevice(deviceID: 10, name: "Scarlett 2i2", uid: "usb-scarlett", inputChannels: 2, outputChannels: 2, sampleRate: 48000)
        let hardware = MockAudioHardware(devices: [usb], defaultInputID: 10, defaultOutputID: 10)
        let backend = MockAudioBackend()
        backend.componentAvailable = true
        backend.returnsStandInUnit = true
        let defaults = makeIsolatedDefaults()
        defaults.set(true, forKey: StartupPreferenceKeys.autoStartEngine)
        defaults.set(false, forKey: StartupPreferenceKeys.autoReconnectAudio)
        defaults.set("usb-scarlett", forKey: "pluck.selectedInputUID")
        defaults.set("usb-scarlett", forKey: "pluck.selectedOutputUID")

        let manager = AudioEngineManager(
            hardware: hardware,
            backend: backend,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: defaults,
            stateDirectoryURL: makeStateDirectory()
        )
        manager.activate()
        await waitUntil { manager.isRunning }
        XCTAssertEqual(backend.configureCount, 1)

        // Mid-session disconnect stops the engine.
        hardware.simulateDeviceListChange([])
        await waitUntil { manager.engineState.isError && !backend.isRunning }
        XCTAssertEqual(backend.configureCount, 1)

        // Reconnecting later must NOT auto-restart.
        hardware.simulateDeviceListChange([usb])
        await waitUntil { manager.availableDevices.contains(where: { $0.uid == "usb-scarlett" }) }
        XCTAssertFalse(manager.isRunning)
        XCTAssertEqual(backend.configureCount, 1)
    }

    @MainActor
    func testLaunchFullScreenControllerRespectsPreferenceAndFiresOnce() {
        let disabledDefaults = makeIsolatedDefaults()
        let disabledController = LaunchFullScreenController(userDefaults: disabledDefaults)
        XCTAssertFalse(disabledController.isEnabled)
        XCTAssertFalse(disabledController.shouldEnterFullScreen(isAlreadyFullScreen: false, isEnteringFullScreen: false))

        let alreadyFSDefaults = makeIsolatedDefaults()
        alreadyFSDefaults.set(true, forKey: StartupPreferenceKeys.openInFullScreen)
        let alreadyFSController = LaunchFullScreenController(userDefaults: alreadyFSDefaults)
        XCTAssertTrue(alreadyFSController.isEnabled)
        XCTAssertFalse(alreadyFSController.shouldEnterFullScreen(isAlreadyFullScreen: true, isEnteringFullScreen: false))
        XCTAssertFalse(alreadyFSController.shouldEnterFullScreen(isAlreadyFullScreen: false, isEnteringFullScreen: false))

        let enteringDefaults = makeIsolatedDefaults()
        enteringDefaults.set(true, forKey: StartupPreferenceKeys.openInFullScreen)
        let enteringController = LaunchFullScreenController(userDefaults: enteringDefaults)
        XCTAssertFalse(enteringController.shouldEnterFullScreen(isAlreadyFullScreen: false, isEnteringFullScreen: true))

        let enabledDefaults = makeIsolatedDefaults()
        enabledDefaults.set(true, forKey: StartupPreferenceKeys.openInFullScreen)
        let enabledController = LaunchFullScreenController(userDefaults: enabledDefaults)
        XCTAssertTrue(enabledController.shouldEnterFullScreen(isAlreadyFullScreen: false, isEnteringFullScreen: false))
        XCTAssertFalse(enabledController.shouldEnterFullScreen(isAlreadyFullScreen: false, isEnteringFullScreen: false))
    }

    @MainActor
    func testPersistCurrentDeviceSelectionsIfNeededDoesNotOverwriteSavedUIDs() {
        let dev1 = AudioDevice(deviceID: 10, name: "Scarlett", uid: "scarlett-uid", inputChannels: 2, outputChannels: 2, sampleRate: 48000)
        let hardware = MockAudioHardware(devices: [dev1], defaultInputID: 10, defaultOutputID: 10)
        let backend = MockAudioBackend()

        // Empty defaults -> persists current default devices.
        let emptyDefaults = makeIsolatedDefaults()
        let manager1 = AudioEngineManager(hardware: hardware, backend: backend, userDefaults: emptyDefaults, stateDirectoryURL: makeStateDirectory())
        manager1.persistCurrentDeviceSelectionsIfNeeded()
        XCTAssertEqual(emptyDefaults.string(forKey: "pluck.selectedInputUID"), "scarlett-uid")
        XCTAssertEqual(emptyDefaults.string(forKey: "pluck.selectedOutputUID"), "scarlett-uid")

        // Existing saved UIDs -> must not overwrite.
        let existingDefaults = makeIsolatedDefaults()
        existingDefaults.set("saved-in-uid", forKey: "pluck.selectedInputUID")
        existingDefaults.set("saved-out-uid", forKey: "pluck.selectedOutputUID")
        let manager2 = AudioEngineManager(hardware: hardware, backend: backend, userDefaults: existingDefaults, stateDirectoryURL: makeStateDirectory())
        manager2.persistCurrentDeviceSelectionsIfNeeded()
        XCTAssertEqual(existingDefaults.string(forKey: "pluck.selectedInputUID"), "saved-in-uid")
        XCTAssertEqual(existingDefaults.string(forKey: "pluck.selectedOutputUID"), "saved-out-uid")
    }

    // MARK: - Auto-Reconnect Audio Tests

    @MainActor
    func testAutoReconnectResumesEngineAndRestoresInputChannelWhenInterfaceReturns() async {
        let usb = AudioDevice(deviceID: 10, name: "Scarlett 2i2", uid: "usb-scarlett", inputChannels: 2, outputChannels: 2, sampleRate: 48000)
        let hardware = MockAudioHardware(devices: [usb], defaultInputID: 10, defaultOutputID: 10)
        let backend = MockAudioBackend()
        let defaults = makeIsolatedDefaults()
        defaults.set(1, forKey: "pluck.selectedInputChannel")
        defaults.set("usb-scarlett", forKey: "pluck.selectedInputUID")
        defaults.set("usb-scarlett", forKey: "pluck.selectedOutputUID")

        let manager = AudioEngineManager(
            hardware: hardware,
            backend: backend,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: defaults,
            stateDirectoryURL: makeStateDirectory(),
            reconnectSettleDelay: 0,
            reconnectRetryDelay: 0.01
        )
        manager.startEngine()
        await waitUntil { manager.isRunning }
        XCTAssertEqual(manager.selectedInputChannel, 1)
        XCTAssertEqual(backend.configureCount, 1)

        hardware.simulateDeviceListChange([])
        await waitUntil { manager.engineState == .waitingForReconnect("Scarlett 2i2") && !backend.isRunning }
        XCTAssertEqual(manager.disconnectedInputDevice?.uid, "usb-scarlett")
        XCTAssertEqual(manager.disconnectedOutputDevice?.uid, "usb-scarlett")
        XCTAssertNil(manager.selectedInputDevice)
        XCTAssertNil(manager.selectedOutputDevice)

        hardware.simulateDeviceListChange([usb])
        await waitUntil { manager.isRunning }
        XCTAssertEqual(manager.selectedInputDevice?.uid, "usb-scarlett")
        XCTAssertEqual(manager.selectedOutputDevice?.uid, "usb-scarlett")
        XCTAssertEqual(manager.selectedInputChannel, 1)
        XCTAssertNil(manager.disconnectedInputDevice)
        XCTAssertNil(manager.disconnectedOutputDevice)
        XCTAssertEqual(backend.configureCount, 2)
        XCTAssertTrue(manager.buildDiagnosticsReport().contains("Auto-Reconnect Audio=true"))
    }

    @MainActor
    func testAutoReconnectWhenStoppedReselectsWithoutStartingEngine() async {
        let usb = AudioDevice(deviceID: 10, name: "Scarlett 2i2", uid: "usb-scarlett", inputChannels: 2, outputChannels: 2, sampleRate: 48000)
        let hardware = MockAudioHardware(devices: [usb], defaultInputID: 10, defaultOutputID: 10)
        let backend = MockAudioBackend()
        let defaults = makeIsolatedDefaults()

        let manager = AudioEngineManager(
            hardware: hardware,
            backend: backend,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: defaults,
            stateDirectoryURL: makeStateDirectory(),
            reconnectSettleDelay: 0,
            reconnectRetryDelay: 0.01
        )
        manager.activate()
        await waitUntil { manager.availableDevices.contains(where: { $0.uid == "usb-scarlett" }) }

        hardware.simulateDeviceListChange([])
        await waitUntil { manager.engineState == .waitingForReconnect("Scarlett 2i2") }
        XCTAssertEqual(manager.disconnectedInputDevice?.name, "Scarlett 2i2")

        hardware.simulateDeviceListChange([usb])
        await waitUntil { manager.selectedInputDevice?.uid == "usb-scarlett" && manager.disconnectedInputDevice == nil }
        XCTAssertFalse(manager.isRunning)
        XCTAssertEqual(backend.configureCount, 0)
        XCTAssertEqual(manager.engineState, .idle)
    }

    @MainActor
    func testAutoReconnectMatchesByExactNameWhenUSBPortChangesUID() async {
        let usbPort1 = AudioDevice(deviceID: 10, name: "Scarlett 2i2", uid: "scarlett-port-1", inputChannels: 2, outputChannels: 2, sampleRate: 48000)
        let usbPort2 = AudioDevice(deviceID: 11, name: "Scarlett 2i2", uid: "scarlett-port-2", inputChannels: 2, outputChannels: 2, sampleRate: 48000)
        let hardware = MockAudioHardware(devices: [usbPort1], defaultInputID: 10, defaultOutputID: 10)
        let backend = MockAudioBackend()
        let defaults = makeIsolatedDefaults()

        let manager = AudioEngineManager(
            hardware: hardware,
            backend: backend,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: defaults,
            stateDirectoryURL: makeStateDirectory(),
            reconnectSettleDelay: 0,
            reconnectRetryDelay: 0.01
        )
        manager.startEngine()
        await waitUntil { manager.isRunning }

        hardware.simulateDeviceListChange([])
        await waitUntil { manager.engineState == .waitingForReconnect("Scarlett 2i2") }

        hardware.simulateDeviceListChange([usbPort2])
        await waitUntil { manager.isRunning }
        XCTAssertEqual(manager.selectedInputDevice?.uid, "scarlett-port-2")
        XCTAssertEqual(manager.selectedOutputDevice?.uid, "scarlett-port-2")
        XCTAssertEqual(defaults.string(forKey: "pluck.selectedInputUID"), "scarlett-port-2")
        XCTAssertEqual(defaults.string(forKey: "pluck.selectedOutputUID"), "scarlett-port-2")
    }

    @MainActor
    func testAutoReconnectDualDeviceWaitsForBothToReturn() async {
        let usb = AudioDevice(deviceID: 10, name: "Scarlett 2i2", uid: "usb-scarlett", inputChannels: 2, outputChannels: 2, sampleRate: 48000)
        let headphones = AudioDevice(deviceID: 20, name: "Headphones", uid: "hp-uid", inputChannels: 0, outputChannels: 2, sampleRate: 48000)
        let hardware = MockAudioHardware(devices: [usb, headphones], defaultInputID: 10, defaultOutputID: 20)
        let backend = MockAudioBackend()
        let defaults = makeIsolatedDefaults()

        let manager = AudioEngineManager(
            hardware: hardware,
            backend: backend,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: defaults,
            stateDirectoryURL: makeStateDirectory(),
            reconnectSettleDelay: 0,
            reconnectRetryDelay: 0.01
        )
        manager.startEngine()
        await waitUntil { manager.isRunning }

        hardware.simulateDeviceListChange([])
        await waitUntil { manager.engineState == .waitingForReconnect("Scarlett 2i2 and Headphones") }

        hardware.simulateDeviceListChange([usb])
        await waitUntil { manager.selectedInputDevice?.uid == "usb-scarlett" && manager.disconnectedInputDevice == nil }
        XCTAssertEqual(manager.disconnectedOutputDevice?.uid, "hp-uid")
        XCTAssertEqual(manager.engineState, .waitingForReconnect("Headphones"))
        XCTAssertFalse(manager.isRunning)
        XCTAssertEqual(backend.configureCount, 1)

        hardware.simulateDeviceListChange([usb, headphones])
        await waitUntil { manager.isRunning }
        XCTAssertEqual(manager.selectedOutputDevice?.uid, "hp-uid")
        XCTAssertEqual(backend.configureCount, 2)
    }

    @MainActor
    func testAutoReconnectCancelledByStopOrManualDevicePick() async {
        let usb = AudioDevice(deviceID: 10, name: "Scarlett 2i2", uid: "usb-scarlett", inputChannels: 2, outputChannels: 2, sampleRate: 48000)
        let alt = AudioDevice(deviceID: 15, name: "Other Interface", uid: "other-uid", inputChannels: 2, outputChannels: 2, sampleRate: 48000)

        // Case 1: Cancelled by stopEngine()
        let stopHardware = MockAudioHardware(devices: [usb], defaultInputID: 10, defaultOutputID: 10)
        let stopBackend = MockAudioBackend()
        let stopManager = AudioEngineManager(
            hardware: stopHardware,
            backend: stopBackend,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: makeIsolatedDefaults(),
            stateDirectoryURL: makeStateDirectory(),
            reconnectSettleDelay: 0,
            reconnectRetryDelay: 0.01
        )
        stopManager.startEngine()
        await waitUntil { stopManager.isRunning }

        stopHardware.simulateDeviceListChange([])
        await waitUntil { stopManager.engineState == .waitingForReconnect("Scarlett 2i2") }
        stopManager.stopEngine()
        XCTAssertNil(stopManager.disconnectedInputDevice)
        XCTAssertEqual(stopManager.engineState, .idle)

        stopHardware.simulateDeviceListChange([usb])
        await waitUntil { stopManager.availableDevices.contains(where: { $0.uid == "usb-scarlett" }) }
        XCTAssertFalse(stopManager.isRunning)
        XCTAssertEqual(stopBackend.configureCount, 1)

        // Case 2: Cancelled by manual device selection
        let pickHardware = MockAudioHardware(devices: [usb, alt], defaultInputID: 10, defaultOutputID: 10)
        let pickBackend = MockAudioBackend()
        let pickManager = AudioEngineManager(
            hardware: pickHardware,
            backend: pickBackend,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: makeIsolatedDefaults(),
            stateDirectoryURL: makeStateDirectory(),
            reconnectSettleDelay: 0,
            reconnectRetryDelay: 0.01
        )
        pickManager.startEngine()
        await waitUntil { pickManager.isRunning }

        pickHardware.simulateDeviceListChange([alt])
        await waitUntil { pickManager.engineState == .waitingForReconnect("Scarlett 2i2") }
        pickManager.selectedInputDevice = alt
        pickManager.selectedOutputDevice = alt
        XCTAssertNil(pickManager.disconnectedInputDevice)
        XCTAssertNil(pickManager.disconnectedOutputDevice)

        pickHardware.simulateDeviceListChange([alt, usb])
        await waitUntil { pickManager.availableDevices.contains(where: { $0.uid == "usb-scarlett" }) }
        XCTAssertEqual(pickManager.selectedInputDevice?.uid, "other-uid")
        XCTAssertFalse(pickManager.isRunning)
        XCTAssertEqual(pickBackend.configureCount, 1)
    }

    @MainActor
    func testAutoReconnectDisabledFallsBackToErrorAndManualRestart() async {
        let usb = AudioDevice(deviceID: 10, name: "Scarlett 2i2", uid: "usb-scarlett", inputChannels: 2, outputChannels: 2, sampleRate: 48000)
        let hardware = MockAudioHardware(devices: [usb], defaultInputID: 10, defaultOutputID: 10)
        let backend = MockAudioBackend()
        let defaults = makeIsolatedDefaults()
        defaults.set(false, forKey: StartupPreferenceKeys.autoReconnectAudio)

        let manager = AudioEngineManager(
            hardware: hardware,
            backend: backend,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: defaults,
            stateDirectoryURL: makeStateDirectory(),
            reconnectSettleDelay: 0,
            reconnectRetryDelay: 0.01
        )
        manager.startEngine()
        await waitUntil { manager.isRunning }

        hardware.simulateDeviceListChange([])
        await waitUntil { manager.engineState.isError && !backend.isRunning }
        XCTAssertEqual(backend.configureCount, 1)

        hardware.simulateDeviceListChange([usb])
        await waitUntil { manager.availableDevices.contains(where: { $0.uid == "usb-scarlett" }) }
        XCTAssertFalse(manager.isRunning)
        XCTAssertEqual(backend.configureCount, 1)
    }

    @MainActor
    func testAutoReconnectRetriesOnceOnTransientStartFailure() async {
        let usb = AudioDevice(deviceID: 10, name: "Scarlett 2i2", uid: "usb-scarlett", inputChannels: 2, outputChannels: 2, sampleRate: 48000)
        let hardware = MockAudioHardware(devices: [usb], defaultInputID: 10, defaultOutputID: 10)
        let backend = MockAudioBackend()
        let defaults = makeIsolatedDefaults()

        let manager = AudioEngineManager(
            hardware: hardware,
            backend: backend,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: defaults,
            stateDirectoryURL: makeStateDirectory(),
            reconnectSettleDelay: 0,
            reconnectRetryDelay: 0.02
        )
        manager.startEngine()
        await waitUntil { manager.isRunning }
        XCTAssertEqual(backend.configureCount, 1)

        hardware.simulateDeviceListChange([])
        await waitUntil { manager.engineState == .waitingForReconnect("Scarlett 2i2") }

        // First reconnect attempt fails transiently; second retry succeeds.
        backend.shouldThrowOnStart = true
        manager.engineStartCallbackObserver = nil
        hardware.simulateDeviceListChange([usb])
        await waitUntil { backend.configureCount >= 2 }
        backend.shouldThrowOnStart = false

        await waitUntil { manager.isRunning }
        XCTAssertEqual(backend.configureCount, 3)
        XCTAssertTrue(manager.isRunning)
    }

    // MARK: - Donation Prompt Tests

    @MainActor
    private func makeTestWindow() -> NSWindow {
        NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
    }

    @MainActor
    func testDonationPromptTriggersOnceOnFifthUserLaunch() async {
        let defaults = makeIsolatedDefaults()
        let window = makeTestWindow()
        var presentedCount = 0

        for launch in 1...4 {
            let controller = DonationPromptController(
                userDefaults: defaults,
                settleDelay: 0.01,
                fullScreenPollInterval: 0.01,
                presentAlert: { _, completion in
                    presentedCount += 1
                    completion(false)
                }
            )
            XCTAssertFalse(controller.recordAppLaunch(), "Launch \(launch) should not trigger")
            controller.attachIfNeeded(to: window)
            try? await Task.sleep(nanoseconds: 50_000_000)
            XCTAssertEqual(presentedCount, 0)
            XCTAssertEqual(defaults.integer(forKey: DonationPromptKeys.launchCount), launch)
        }

        let fifth = DonationPromptController(
            userDefaults: defaults,
            settleDelay: 0.01,
            fullScreenPollInterval: 0.01,
            presentAlert: { _, completion in
                presentedCount += 1
                completion(false)
            }
        )
        XCTAssertTrue(fifth.recordAppLaunch())
        fifth.attachIfNeeded(to: window)
        await waitUntil { presentedCount == 1 }
        XCTAssertTrue(defaults.bool(forKey: DonationPromptKeys.hasShownPrompt))

        let sixth = DonationPromptController(
            userDefaults: defaults,
            settleDelay: 0.01,
            fullScreenPollInterval: 0.01,
            presentAlert: { _, completion in
                presentedCount += 1
                completion(false)
            }
        )
        XCTAssertFalse(sixth.recordAppLaunch())
        sixth.attachIfNeeded(to: window)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(presentedCount, 1)
    }

    @MainActor
    func testPluginSwitchRelaunchDoesNotCountTowardDonationPrompt() async throws {
        let defaults = makeIsolatedDefaults()
        defaults.set(4, forKey: DonationPromptKeys.launchCount)

        let backend = MockAudioBackend()
        backend.componentAvailable = true
        backend.returnsStandInUnit = true
        let manager = AudioEngineManager(
            hardware: MockAudioHardware(devices: []),
            backend: backend,
            userDefaults: defaults,
            stateDirectoryURL: makeStateDirectory()
        )
        var relaunches = 0
        manager.relaunchHandler = { relaunches += 1; return true }
        manager.activate()
        await waitUntil { manager.pluginLoadedInProcess != nil }

        manager.selectPlugin(.helixNative)
        XCTAssertEqual(relaunches, 1)
        XCTAssertTrue(defaults.bool(forKey: DonationPromptKeys.skipLaunchCountOnNextLaunch))

        var presented = false
        let relaunchedController = DonationPromptController(
            userDefaults: defaults,
            settleDelay: 0.01,
            presentAlert: { _, completion in
                presented = true
                completion(false)
            }
        )
        XCTAssertFalse(relaunchedController.recordAppLaunch())
        XCTAssertFalse(defaults.bool(forKey: DonationPromptKeys.skipLaunchCountOnNextLaunch))
        XCTAssertEqual(defaults.integer(forKey: DonationPromptKeys.launchCount), 4)
        XCTAssertFalse(presented)
    }

    @MainActor
    func testUpdateRelaunchSkipsCountingAndResumesOnNextUserLaunch() {
        let defaults = makeIsolatedDefaults()
        defaults.set(4, forKey: DonationPromptKeys.launchCount)

        DonationPromptController.markInternalRelaunch(in: defaults)
        let skipped = DonationPromptController(userDefaults: defaults)
        XCTAssertFalse(skipped.recordAppLaunch())
        XCTAssertEqual(defaults.integer(forKey: DonationPromptKeys.launchCount), 4)
        XCTAssertFalse(defaults.bool(forKey: DonationPromptKeys.skipLaunchCountOnNextLaunch))

        let nextUserLaunch = DonationPromptController(userDefaults: defaults)
        XCTAssertTrue(nextUserLaunch.recordAppLaunch())
        XCTAssertEqual(defaults.integer(forKey: DonationPromptKeys.launchCount), 5)
    }

    @MainActor
    func testMenuDonateDoesNotSuppressFifthLaunchPrompt() async {
        let defaults = makeIsolatedDefaults()
        let window = makeTestWindow()
        var openedURLs: [URL] = []
        var presentedCount = 0

        let early = DonationPromptController(
            userDefaults: defaults,
            settleDelay: 0.01,
            openURL: { openedURLs.append($0) }
        )
        early.openDonationPage()
        XCTAssertEqual(openedURLs, [DonationSupport.donateURL])
        XCTAssertFalse(defaults.bool(forKey: DonationPromptKeys.hasShownPrompt))

        defaults.set(4, forKey: DonationPromptKeys.launchCount)
        let fifth = DonationPromptController(
            userDefaults: defaults,
            settleDelay: 0.01,
            openURL: { openedURLs.append($0) },
            presentAlert: { _, completion in
                presentedCount += 1
                completion(false)
            }
        )
        XCTAssertTrue(fifth.recordAppLaunch())
        fifth.attachIfNeeded(to: window)
        await waitUntil { presentedCount == 1 }
        XCTAssertEqual(openedURLs, [DonationSupport.donateURL])
    }

    @MainActor
    func testDonationAlertButtonsOpenURLOnlyOnDonate() async {
        let donateDefaults = makeIsolatedDefaults()
        donateDefaults.set(4, forKey: DonationPromptKeys.launchCount)
        var donateURLs: [URL] = []
        let donateWindow = makeTestWindow()
        let donateController = DonationPromptController(
            userDefaults: donateDefaults,
            settleDelay: 0.01,
            openURL: { donateURLs.append($0) },
            presentAlert: { _, completion in completion(true) }
        )
        XCTAssertTrue(donateController.recordAppLaunch())
        donateController.attachIfNeeded(to: donateWindow)
        await waitUntil { donateURLs.count == 1 }
        XCTAssertEqual(donateURLs, [DonationSupport.donateURL])
        XCTAssertTrue(donateDefaults.bool(forKey: DonationPromptKeys.hasShownPrompt))

        let dismissDefaults = makeIsolatedDefaults()
        dismissDefaults.set(4, forKey: DonationPromptKeys.launchCount)
        var dismissURLs: [URL] = []
        var dismissPresented = false
        let dismissWindow = makeTestWindow()
        let dismissController = DonationPromptController(
            userDefaults: dismissDefaults,
            settleDelay: 0.01,
            openURL: { dismissURLs.append($0) },
            presentAlert: { _, completion in
                dismissPresented = true
                completion(false)
            }
        )
        XCTAssertTrue(dismissController.recordAppLaunch())
        dismissController.attachIfNeeded(to: dismissWindow)
        await waitUntil { dismissPresented }
        XCTAssertTrue(dismissURLs.isEmpty)
        XCTAssertTrue(dismissDefaults.bool(forKey: DonationPromptKeys.hasShownPrompt))
    }

    @MainActor
    func testDonationPromptMarksShownImmediatelyOnPresentation() async {
        let defaults = makeIsolatedDefaults()
        defaults.set(4, forKey: DonationPromptKeys.launchCount)
        let window = makeTestWindow()
        var presented = false

        let controller = DonationPromptController(
            userDefaults: defaults,
            settleDelay: 0.01,
            presentAlert: { _, _ in
                // Deliberately never invoke completion (simulates quitting while sheet is open).
                presented = true
            }
        )
        XCTAssertTrue(controller.recordAppLaunch())
        controller.attachIfNeeded(to: window)
        await waitUntil { presented }
        XCTAssertTrue(defaults.bool(forKey: DonationPromptKeys.hasShownPrompt))

        let next = DonationPromptController(userDefaults: defaults)
        XCTAssertFalse(next.recordAppLaunch())
    }

    @MainActor
    func testDonationPromptRetriesNextLaunchIfPreviousTerminatedBeforePresentation() async {
        let defaults = makeIsolatedDefaults()
        defaults.set(4, forKey: DonationPromptKeys.launchCount)

        // Launch 5 exits before the sheet is ever presented.
        let fifth = DonationPromptController(userDefaults: defaults, settleDelay: 10.0)
        XCTAssertTrue(fifth.recordAppLaunch())
        fifth.cancelPendingPresentation()
        XCTAssertFalse(defaults.bool(forKey: DonationPromptKeys.hasShownPrompt))

        var presented = false
        let window = makeTestWindow()
        let sixth = DonationPromptController(
            userDefaults: defaults,
            settleDelay: 0.01,
            presentAlert: { _, completion in
                presented = true
                completion(false)
            }
        )
        XCTAssertTrue(sixth.recordAppLaunch())
        sixth.attachIfNeeded(to: window)
        await waitUntil { presented }
        XCTAssertTrue(defaults.bool(forKey: DonationPromptKeys.hasShownPrompt))
    }

    @MainActor
    func testDonationPromptHandlesLegacyAndCorruptDefaults() {
        let legacyDefaults = makeIsolatedDefaults()
        legacyDefaults.set(SupportedPlugin.helixNative.rawValue, forKey: "pluck.selectedPlugin")
        legacyDefaults.set(128, forKey: "pluck.bufferSize")
        let legacy = DonationPromptController(userDefaults: legacyDefaults)
        XCTAssertFalse(legacy.recordAppLaunch())
        XCTAssertEqual(legacyDefaults.integer(forKey: DonationPromptKeys.launchCount), 1)

        let corruptStringDefaults = makeIsolatedDefaults()
        corruptStringDefaults.set("not-a-number", forKey: DonationPromptKeys.launchCount)
        let corruptString = DonationPromptController(userDefaults: corruptStringDefaults)
        XCTAssertFalse(corruptString.recordAppLaunch())
        XCTAssertEqual(corruptStringDefaults.integer(forKey: DonationPromptKeys.launchCount), 1)

        let negativeDefaults = makeIsolatedDefaults()
        negativeDefaults.set(-3, forKey: DonationPromptKeys.launchCount)
        let negative = DonationPromptController(userDefaults: negativeDefaults)
        XCTAssertFalse(negative.recordAppLaunch())
        XCTAssertEqual(negativeDefaults.integer(forKey: DonationPromptKeys.launchCount), 1)
    }

    @MainActor
    func testDonationPromptDefersUntilFullScreenTransitionFinishes() async {
        let defaults = makeIsolatedDefaults()
        defaults.set(4, forKey: DonationPromptKeys.launchCount)
        let window = makeTestWindow()
        var inTransition = true
        var presented = false

        let controller = DonationPromptController(
            userDefaults: defaults,
            settleDelay: 0.02,
            fullScreenPollInterval: 0.02,
            isFullScreenTransitionInFlight: { inTransition },
            presentAlert: { _, completion in
                presented = true
                completion(false)
            }
        )
        XCTAssertTrue(controller.recordAppLaunch())
        controller.attachIfNeeded(to: window)

        try? await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertFalse(presented)

        inTransition = false
        await waitUntil { presented }
        XCTAssertTrue(defaults.bool(forKey: DonationPromptKeys.hasShownPrompt))
    }

    // MARK: - CPU / Audio DSP Load Meter Tests

    func testCPUMeterPureHelpers() {
        XCTAssertEqual(CPUMeter.severity(forLoad: 0.95, isRunning: false, hasOverloaded: true), .idle)
        XCTAssertEqual(CPUMeter.severity(forLoad: 0.0, isRunning: true, hasOverloaded: false), .normal)
        XCTAssertEqual(CPUMeter.severity(forLoad: 0.69, isRunning: true, hasOverloaded: false), .normal)
        XCTAssertEqual(CPUMeter.severity(forLoad: 0.70, isRunning: true, hasOverloaded: false), .warning)
        XCTAssertEqual(CPUMeter.severity(forLoad: 0.89, isRunning: true, hasOverloaded: false), .warning)
        XCTAssertEqual(CPUMeter.severity(forLoad: 0.90, isRunning: true, hasOverloaded: false), .critical)
        XCTAssertEqual(CPUMeter.severity(forLoad: 0.12, isRunning: true, hasOverloaded: true), .critical)

        XCTAssertEqual(CPUMeter.barFill(forLoad: 0.5, isRunning: false), 0.0)
        XCTAssertEqual(CPUMeter.barFill(forLoad: -0.2, isRunning: true), 0.0)
        XCTAssertEqual(CPUMeter.barFill(forLoad: 1.4, isRunning: true), 1.0)
        XCTAssertEqual(CPUMeter.barFill(forLoad: .nan, isRunning: true), 0.0)
        XCTAssertEqual(CPUMeter.barFill(forLoad: 0.42, isRunning: true), 0.42, accuracy: 0.0001)

        XCTAssertEqual(CPUMeter.formattedPercent(-0.1), "0%")
        XCTAssertEqual(CPUMeter.formattedPercent(.nan), "0%")
        XCTAssertEqual(CPUMeter.formattedPercent(0.0), "0%")
        XCTAssertEqual(CPUMeter.formattedPercent(0.144), "14%")
        XCTAssertEqual(CPUMeter.formattedPercent(0.146), "15%")
        XCTAssertEqual(CPUMeter.formattedPercent(12.5), "999%")

        XCTAssertNil(CPUMeter.bufferBudgetMs(bufferSize: 0, sampleRate: 48000))
        XCTAssertNil(CPUMeter.bufferBudgetMs(bufferSize: 128, sampleRate: 0))
        let budget = CPUMeter.bufferBudgetMs(bufferSize: 128, sampleRate: 48000)
        XCTAssertEqual(budget ?? 0, 2.6667, accuracy: 0.001)

        XCTAssertEqual(CPUMeter.formatSampleRateKHz(48000), "48")
        XCTAssertEqual(CPUMeter.formatSampleRateKHz(44100), "44.1")

        XCTAssertEqual(
            CPUMeter.tooltipText(isRunning: false, avgLoad: 0.5, peakLoad: 0.8, overloadCount: 2, bufferSize: 128, sampleRate: 48000),
            "Audio DSP Load · Engine stopped"
        )
        let runningTooltip = CPUMeter.tooltipText(
            isRunning: true,
            avgLoad: 0.14,
            peakLoad: 0.32,
            overloadCount: 0,
            bufferSize: 128,
            sampleRate: 48000
        )
        XCTAssertTrue(runningTooltip.contains("Avg 14%"))
        XCTAssertTrue(runningTooltip.contains("Peak 32%"))
        XCTAssertTrue(runningTooltip.contains("Budget 2.67 ms (128 @ 48 kHz)"))
        XCTAssertTrue(runningTooltip.contains("Click to reset peak"))

        let overloadTooltip = CPUMeter.tooltipText(
            isRunning: true,
            avgLoad: 0.25,
            peakLoad: 1.15,
            overloadCount: 1,
            bufferSize: 128,
            sampleRate: 44100
        )
        XCTAssertTrue(overloadTooltip.contains("1 overload"))
        XCTAssertTrue(overloadTooltip.contains("44.1 kHz"))
        XCTAssertTrue(overloadTooltip.contains("Click to reset"))

        let multiOverloadTooltip = CPUMeter.tooltipText(
            isRunning: true,
            avgLoad: 0.25,
            peakLoad: 1.15,
            overloadCount: 3,
            bufferSize: 128,
            sampleRate: 48000
        )
        XCTAssertTrue(multiOverloadTooltip.contains("3 overloads"))

        XCTAssertEqual(CPUMeter.diagnosticsSummary(isRunning: false, avgLoad: 0.5, peakLoad: 0.8, overloadCount: 2), "Inactive")
        XCTAssertEqual(CPUMeter.diagnosticsSummary(isRunning: true, avgLoad: 0.14, peakLoad: 0.42, overloadCount: 0), "avg 14% (peak 42%, 0 overloads)")
        XCTAssertEqual(CPUMeter.diagnosticsSummary(isRunning: true, avgLoad: 0.14, peakLoad: 1.05, overloadCount: 1), "avg 14% (peak 105%, 1 overload)")
    }

    func testDSPLoadMetricsSmoothingPeakOverloadsAndReset() {
        let metrics = DSPLoadMetrics()
        let initial = metrics.consumeSnapshot()
        XCTAssertFalse(initial.hasSample)
        XCTAssertEqual(initial.avgLoad, 0.0)
        XCTAssertEqual(initial.windowPeakLoad, 0.0)
        XCTAssertEqual(initial.newOverloads, 0)

        // 128 frames @ 48 kHz => budget ≈ 2,666,666.67 ns.
        let halfBudgetNs: UInt64 = 1_333_333
        metrics.recordRenderCycle(elapsedNanoseconds: halfBudgetNs, frameCount: 128, sampleRate: 48000)
        let first = metrics.consumeSnapshot()
        XCTAssertTrue(first.hasSample)
        XCTAssertEqual(first.avgLoad, 0.5, accuracy: 0.01)
        XCTAssertEqual(first.windowPeakLoad, 0.5, accuracy: 0.01)
        XCTAssertEqual(first.newOverloads, 0)
        XCTAssertEqual(first.lastFrameCount, 128)

        // Window peak clears after consume.
        let afterConsume = metrics.consumeSnapshot()
        XCTAssertEqual(afterConsume.windowPeakLoad, 0.0)
        XCTAssertEqual(afterConsume.newOverloads, 0)

        // Record an overload spike and confirm accumulation + EMA convergence.
        let overloadNs: UInt64 = 3_200_000 // ~120%
        metrics.recordRenderCycle(elapsedNanoseconds: overloadNs, frameCount: 128, sampleRate: 48000)
        metrics.recordRenderCycle(elapsedNanoseconds: overloadNs, frameCount: 128, sampleRate: 48000)
        let spike = metrics.consumeSnapshot()
        XCTAssertGreaterThan(spike.avgLoad, first.avgLoad)
        XCTAssertEqual(spike.windowPeakLoad, 1.2, accuracy: 0.01)
        XCTAssertEqual(spike.newOverloads, 2)

        for _ in 0..<400 {
            metrics.recordRenderCycle(elapsedNanoseconds: 533_333, frameCount: 128, sampleRate: 48000) // ~20%
        }
        let settled = metrics.consumeSnapshot()
        XCTAssertEqual(settled.avgLoad, 0.2, accuracy: 0.02)

        metrics.reset()
        let resetSnap = metrics.consumeSnapshot()
        XCTAssertFalse(resetSnap.hasSample)
        XCTAssertEqual(resetSnap.avgLoad, 0.0)
        XCTAssertEqual(resetSnap.windowPeakLoad, 0.0)
        XCTAssertEqual(resetSnap.newOverloads, 0)
        XCTAssertEqual(resetSnap.lastFrameCount, 0)
    }

    func testDSPLoadMetricsConcurrentProducerConsumerTSan() {
        let metrics = DSPLoadMetrics()
        let totalCycles = 2_000
        let producerDone = expectation(description: "producer finished")
        let producerQueue = DispatchQueue(label: "pl.tepper.pluck.test.dsp.producer")
        let consumerQueue = DispatchQueue(label: "pl.tepper.pluck.test.dsp.consumer")

        var producedOverloads: UInt32 = 0
        var consumedOverloads: UInt32 = 0
        let consumerLock = NSLock()
        var stopConsumer = false

        producerQueue.async {
            for i in 0..<totalCycles {
                let isOverload = (i % 25 == 0)
                let ns: UInt64 = isOverload ? 3_000_000 : 500_000
                if isOverload {
                    producedOverloads += 1
                }
                metrics.recordRenderCycle(elapsedNanoseconds: ns, frameCount: 128, sampleRate: 48000)
            }
            producerDone.fulfill()
        }

        let consumerGroup = DispatchGroup()
        consumerGroup.enter()
        consumerQueue.async {
            while true {
                let snap = metrics.consumeSnapshot()
                consumedOverloads += snap.newOverloads
                let done = consumerLock.withLock { stopConsumer }
                if done {
                    let finalSnap = metrics.consumeSnapshot()
                    consumedOverloads += finalSnap.newOverloads
                    break
                }
                Thread.sleep(forTimeInterval: 0.0005)
            }
            consumerGroup.leave()
        }

        wait(for: [producerDone], timeout: 5.0)
        consumerLock.withLock { stopConsumer = true }
        XCTAssertEqual(consumerGroup.wait(timeout: .now() + 5.0), .success)
        XCTAssertEqual(consumedOverloads, producedOverloads)
    }

    @MainActor
    func testCPUMeterModelThrottlingPeakOverloadsAndReset() {
        let model = CPUMeterModel(textUpdateTickInterval: 4)
        XCTAssertFalse(model.isRunning)
        XCTAssertEqual(model.percentText, "—")
        XCTAssertEqual(model.severity, .idle)

        model.startSession(bufferSize: 128, sampleRate: 48000)
        XCTAssertTrue(model.isRunning)
        XCTAssertEqual(model.activeBufferSize, 128)
        XCTAssertEqual(model.activeSampleRate, 48000)

        // First valid sample publishes immediately.
        model.update(with: DSPLoadSnapshot(hasSample: true, avgLoad: 0.15, windowPeakLoad: 0.22, newOverloads: 0, lastFrameCount: 128))
        XCTAssertEqual(model.percentText, "15%")
        XCTAssertEqual(model.barLoad, 0.15, accuracy: 0.0001)
        XCTAssertEqual(model.peakLoad, 0.22, accuracy: 0.0001)
        XCTAssertEqual(model.overloadCount, 0)

        // Intermediate ticks update barLoad and peakLoad immediately, but throttle displayLoad text.
        model.update(with: DSPLoadSnapshot(hasSample: true, avgLoad: 0.30, windowPeakLoad: 0.45, newOverloads: 0, lastFrameCount: 128))
        model.update(with: DSPLoadSnapshot(hasSample: true, avgLoad: 0.31, windowPeakLoad: 0.40, newOverloads: 0, lastFrameCount: 128))
        model.update(with: DSPLoadSnapshot(hasSample: true, avgLoad: 0.32, windowPeakLoad: 0.40, newOverloads: 0, lastFrameCount: 128))
        XCTAssertEqual(model.percentText, "15%")
        XCTAssertEqual(model.barLoad, 0.32, accuracy: 0.0001)
        XCTAssertEqual(model.peakLoad, 0.45, accuracy: 0.0001)

        // 4th tick updates the text readout.
        model.update(with: DSPLoadSnapshot(hasSample: true, avgLoad: 0.33, windowPeakLoad: 0.40, newOverloads: 0, lastFrameCount: 128))
        XCTAssertEqual(model.percentText, "33%")

        // Overload publishes immediately without waiting for the throttle interval.
        model.update(with: DSPLoadSnapshot(hasSample: true, avgLoad: 0.95, windowPeakLoad: 1.12, newOverloads: 1, lastFrameCount: 128))
        XCTAssertEqual(model.percentText, "95%")
        XCTAssertEqual(model.overloadCount, 1)
        XCTAssertTrue(model.hasOverloaded)
        XCTAssertEqual(model.severity, .critical)

        // Peak/overload reset keeps live barLoad intact.
        model.clearPeakAndOverloads()
        XCTAssertEqual(model.overloadCount, 0)
        XCTAssertFalse(model.hasOverloaded)
        XCTAssertEqual(model.peakLoad, model.barLoad, accuracy: 0.0001)

        // Full reset returns to dimmed idle state.
        model.reset()
        XCTAssertFalse(model.isRunning)
        XCTAssertEqual(model.percentText, "—")
        XCTAssertEqual(model.barLoad, 0.0)
        XCTAssertEqual(model.peakLoad, 0.0)
        XCTAssertEqual(model.overloadCount, 0)
        XCTAssertNil(model.activeSampleRate)
        XCTAssertEqual(model.severity, .idle)
    }

    func testRampedGainAudioUnitRecordsDSPLoadMetricsOffline() throws {
        let sampleRate = 48000.0
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2))
        let metrics = DSPLoadMetrics()
        let gainPair = try XCTUnwrap(RampedGainAudioUnit.makeNode(initialGainDB: 0.0, dspLoadMetrics: metrics))
        let gainNode = gainPair.node
        let gainUnit = gainPair.unit

        XCTAssertEqual(gainUnit.latency, 0.0)
        XCTAssertEqual(gainUnit.tailTime, 0.0)

        let engine = AVAudioEngine()
        let src = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            for ch in 0..<abl.count {
                if let ptr = abl[ch].mData?.assumingMemoryBound(to: Float.self) {
                    for i in 0..<Int(frameCount) {
                        ptr[i] = 0.25
                    }
                }
            }
            return noErr
        }

        engine.attach(src)
        engine.attach(gainNode)
        engine.connect(src, to: gainNode, format: format)
        engine.connect(gainNode, to: engine.mainMixerNode, format: format)
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: format)

        let blockFrames: AVAudioFrameCount = 256
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: blockFrames)
        try engine.start()
        defer { engine.stop() }

        let outBuf = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: blockFrames))
        for _ in 0..<4 {
            let status = try engine.renderOffline(blockFrames, to: outBuf)
            XCTAssertEqual(status, .success)
        }

        let snap = metrics.consumeSnapshot()
        XCTAssertTrue(snap.hasSample)
        XCTAssertEqual(snap.lastFrameCount, blockFrames)
        XCTAssertGreaterThanOrEqual(snap.avgLoad, 0.0)
        XCTAssertGreaterThanOrEqual(snap.windowPeakLoad, snap.avgLoad)
    }

    @MainActor
    func testAudioEngineManagerCPUMeterLifecycleAndDiagnostics() async {
        let dev = AudioDevice(
            deviceID: 1,
            name: "USB Interface",
            uid: "cpu-test-iface",
            inputChannels: 2,
            outputChannels: 2,
            sampleRate: 48000,
            isMultiOutput: false
        )
        let hardware = MockAudioHardware(devices: [dev], defaultInputID: dev.deviceID, defaultOutputID: dev.deviceID)
        let backend = MockAudioBackend()
        backend.availableSubTypes = [SupportedPlugin.helixNative.componentDescription.componentSubType]
        backend.returnsStandInUnit = true

        let defaults = makeIsolatedDefaults()
        let manager = AudioEngineManager(
            hardware: hardware,
            backend: backend,
            microphonePermission: MockMicrophonePermission(),
            userDefaults: defaults,
            stateDirectoryURL: nil
        )
        manager.selectedBufferSize = 64

        XCTAssertFalse(manager.cpuMeterModel.isRunning)
        XCTAssertTrue(manager.buildDiagnosticsReport().contains("Audio DSP Load: Inactive"))

        manager.activate()
        await waitUntil { manager.activeUnit != nil }

        manager.startEngine()
        await waitUntil { manager.isRunning }

        XCTAssertTrue(manager.cpuMeterModel.isRunning)
        XCTAssertEqual(manager.cpuMeterModel.activeBufferSize, 64)
        XCTAssertEqual(manager.cpuMeterModel.activeSampleRate, 48000)

        let metrics = backend.lastDSPLoadMetrics
        XCTAssertNotNil(metrics)
        // 64 frames @ 48 kHz => budget ≈ 1,333,333 ns; inject ~25% load.
        metrics?.recordRenderCycle(elapsedNanoseconds: 333_333, frameCount: 64, sampleRate: 48000)

        await waitUntil { manager.cpuMeterModel.barLoad > 0.1 }
        XCTAssertEqual(manager.cpuMeterModel.percentText, "25%")
        XCTAssertTrue(manager.buildDiagnosticsReport().contains("Audio DSP Load: avg 25%"))

        manager.stopEngine()
        XCTAssertFalse(manager.cpuMeterModel.isRunning)
        XCTAssertEqual(manager.cpuMeterModel.percentText, "—")
        XCTAssertTrue(manager.buildDiagnosticsReport().contains("Audio DSP Load: Inactive"))
    }

    // MARK: - Output Mute, Pluck MIDI Control, Learn, Log Export & Full-Screen Helix

    @MainActor
    func testOutputGainMuteToggleRestoresPreviousLevelAndNeverPersistsMute() {
        let defaults = makeIsolatedDefaults()
        let model = OutputGainModel(userDefaults: defaults)
        var observed: [Float] = []
        model.onGainChanged = { observed.append($0) }

        model.setGainDB(-6.5, persist: true)
        XCTAssertFalse(model.isMuted)
        XCTAssertEqual(defaults.double(forKey: OutputGainModel.storageKey), -6.5, accuracy: 0.05)

        model.toggleMute()
        XCTAssertTrue(model.isMuted)
        XCTAssertTrue(OutputGain.isMuted(model.gainDB))
        // Mute must never overwrite the saved non-muted gain level.
        XCTAssertEqual(defaults.double(forKey: OutputGainModel.storageKey), -6.5, accuracy: 0.05)

        model.toggleMute()
        XCTAssertFalse(model.isMuted)
        XCTAssertEqual(model.gainDB, -6.5, accuracy: 0.05)

        model.setMuted(true)
        XCTAssertTrue(model.isMuted)
        model.setMuted(true) // idempotent
        XCTAssertEqual(observed.last, OutputGain.mutedDB)
        model.setMuted(false)
        XCTAssertEqual(model.gainDB, -6.5, accuracy: 0.05)

        // Fresh launch after mute restores the last non-muted level.
        model.setMuted(true)
        let relaunched = OutputGainModel(userDefaults: defaults)
        XCTAssertFalse(relaunched.isMuted)
        XCTAssertEqual(relaunched.gainDB, -6.5, accuracy: 0.05)
    }

    func testMIDIControlBindingLearnCandidateMatchingAndTriggerModes() {
        // Any CC value (including 0, used by FootCtrlPlus / M-VAVE Chocolate) is learnable and triggers Toggle.
        let ccPress = MIDIMessage.controlChange(channel: 3, controller: 20, value: 127)
        let ccZero = MIDIMessage.controlChange(channel: 3, controller: 20, value: 0)
        var ccBinding = MIDIControlBinding.fromLearnCandidate(ccZero)
        XCTAssertEqual(ccBinding?.channel, 3)
        XCTAssertEqual(ccBinding?.kind, .controlChange)
        XCTAssertEqual(ccBinding?.number, 20)
        XCTAssertEqual(ccBinding?.triggerMode, .toggle)
        XCTAssertEqual(ccBinding?.passThroughToHelix, false)
        XCTAssertEqual(ccBinding?.displayLabel, "Ch 3 · CC 20")

        // Toggle triggers on any CC value (0...127) on the matching channel.
        XCTAssertEqual(ccBinding?.evaluate(ccPress), .toggle)
        XCTAssertEqual(ccBinding?.evaluate(ccZero), .toggle)
        XCTAssertEqual(ccBinding?.evaluate(.controlChange(channel: 3, controller: 20, value: 63)), .toggle)
        XCTAssertEqual(ccBinding?.evaluate(.controlChange(channel: 4, controller: 20, value: 127)), MIDITriggerIntent.none)

        // Press >= 64 (toggleHigh) ignores momentary low/0 releases.
        ccBinding?.triggerMode = .toggleHigh
        XCTAssertEqual(ccBinding?.evaluate(ccPress), .toggle)
        XCTAssertEqual(ccBinding?.evaluate(ccZero), MIDITriggerIntent.none)
        XCTAssertEqual(ccBinding?.evaluate(.controlChange(channel: 3, controller: 20, value: 63)), MIDITriggerIntent.none)

        // Follow maps >= 64 to setOn and < 64 to setOff.
        ccBinding?.triggerMode = .follow
        XCTAssertEqual(ccBinding?.evaluate(ccPress), .setOn)
        XCTAssertEqual(ccBinding?.evaluate(ccZero), .setOff)

        // Note On vel > 0 is learnable; Note Off and Note On vel 0 are releases.
        let noteOn = MIDIMessage(status: 0x90, data1: 60, data2: 100, byteCount: 3)
        let noteOff = MIDIMessage(status: 0x80, data1: 60, data2: 0, byteCount: 3)
        let noteOnZero = MIDIMessage(status: 0x90, data1: 60, data2: 0, byteCount: 3)
        XCTAssertNil(MIDIControlBinding.fromLearnCandidate(noteOff))
        XCTAssertNil(MIDIControlBinding.fromLearnCandidate(noteOnZero))

        var noteBinding = MIDIControlBinding.fromLearnCandidate(noteOn)
        XCTAssertEqual(noteBinding?.displayLabel, "Ch 1 · Note C4")
        XCTAssertEqual(noteBinding?.evaluate(noteOn), .toggle)
        XCTAssertEqual(noteBinding?.evaluate(noteOff), MIDITriggerIntent.none)
        noteBinding?.triggerMode = .follow
        XCTAssertEqual(noteBinding?.evaluate(noteOn), .setOn)
        XCTAssertEqual(noteBinding?.evaluate(noteOnZero), .setOff)
        XCTAssertEqual(noteBinding?.evaluate(noteOff), .setOff)

        // PC is always toggle.
        let pc = MIDIMessage.programChange(channel: 2, program: 4)
        let pcBinding = MIDIControlBinding.fromLearnCandidate(pc)
        XCTAssertEqual(pcBinding?.displayLabel, "Ch 2 · PC 4")
        XCTAssertEqual(pcBinding?.evaluate(pc), .toggle)

        // Pitch bend / pressure are not learnable.
        XCTAssertNil(MIDIControlBinding.fromLearnCandidate(MIDIMessage(status: 0xE0, data1: 0, data2: 64, byteCount: 3)))
        XCTAssertNil(MIDIControlBinding.fromLearnCandidate(MIDIMessage(status: 0xD0, data1: 42, data2: 0, byteCount: 2)))
    }

    @MainActor
    func testMIDIPluckControlConsumesByDefaultPassThroughAndWorksWhileStopped() async {
        let defaults = makeIsolatedDefaults()
        let hw = MockMIDIHardware()
        let pedal = MIDISource(endpointRef: 11, uniqueID: 111, name: "Test Pedal")
        hw.simulateSetupChanged(newSources: [pedal])

        let manager = MIDIManager(hardware: hw, userDefaults: defaults)
        var triggered: [(PluckMIDIAction, MIDITriggerIntent)] = []
        manager.onPluckAction = { action, intent in
            triggered.append((action, intent))
        }

        let lock = UnfairLock()
        var forwardedToHelix: [[UInt8]] = []
        let scheduleBlock: AUScheduleMIDIEventBlock = { _, _, length, bytesPtr in
            let bytes = Array(UnsafeBufferPointer(start: bytesPtr, count: length))
            lock.withLock { forwardedToHelix.append(bytes) }
        }

        manager.activate()
        manager.attachAudioUnitSink(scheduleBlock)

        // Map CC 20 (Press >= 64, consume by default) to Mute, CC 21 (pass through) to Bypass.
        manager.setBinding(MIDIControlBinding(channel: 1, kind: .controlChange, number: 20, triggerMode: .toggleHigh, passThroughToHelix: false), for: .mute)
        manager.setBinding(MIDIControlBinding(channel: 1, kind: .controlChange, number: 21, triggerMode: .toggle, passThroughToHelix: true), for: .bypassPlugin)

        // Consumed press + release must trigger Mute once, never hit Helix, and show the ignored release in Monitor.
        hw.simulateHardwareMessage(from: pedal, message: .controlChange(channel: 1, controller: 20, value: 127))
        hw.simulateHardwareMessage(from: pedal, message: .controlChange(channel: 1, controller: 20, value: 0))
        await waitUntil { triggered.count == 1 && manager.activityModel.recentEvents.count >= 2 }
        XCTAssertEqual(triggered[0].0, .mute)
        XCTAssertEqual(triggered[0].1, .toggle)
        XCTAssertTrue(lock.withLock { forwardedToHelix.isEmpty })
        XCTAssertEqual(manager.activityModel.recentEvents.first?.deliveryBadgeLabel, "Ignored: Out Mute (val < 64)")
        XCTAssertEqual(manager.activityModel.recentEvents.dropFirst().first?.deliveryBadgeLabel, "Pluck: Out Mute")

        // Pass-through triggers Pluck AND forwards to Helix.
        hw.simulateHardwareMessage(from: pedal, message: .controlChange(channel: 1, controller: 21, value: 127))
        await waitUntil { triggered.count == 2 }
        XCTAssertEqual(triggered[1].0, .bypassPlugin)
        XCTAssertEqual(lock.withLock { forwardedToHelix.count }, 1)
        XCTAssertEqual(manager.activityModel.recentEvents.first?.deliveryBadgeLabel, "Pluck + Helix")

        // Works even when audio engine is stopped.
        manager.detachAudioUnitSink()
        hw.simulateHardwareMessage(from: pedal, message: .controlChange(channel: 1, controller: 20, value: 127))
        await waitUntil { triggered.count == 3 }
        XCTAssertEqual(triggered[2].0, .mute)

        // Blocked when global MIDI input is Off.
        manager.selection = .off
        hw.simulateHardwareMessage(from: pedal, message: .controlChange(channel: 1, controller: 20, value: 127))
        try? await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(triggered.count, 3)

        // Test sender triggers mapped Pluck Control actions even when the engine is stopped.
        manager.selection = .allDevices
        let testPluckStatus = manager.sendTestMessage(.controlChange(channel: 1, controller: 20, value: 127))
        XCTAssertEqual(testPluckStatus, .pluckControl)
        XCTAssertEqual(triggered.count, 4)
        XCTAssertEqual(triggered[3].0, .mute)
        XCTAssertEqual(lock.withLock { forwardedToHelix.count }, 1)

        // Unmapped test sender message forwards straight to Helix when running.
        manager.attachAudioUnitSink(scheduleBlock)
        let testHelixStatus = manager.sendTestMessage(.controlChange(channel: 1, controller: 69, value: 8))
        XCTAssertEqual(testHelixStatus, .forwarded)
        XCTAssertEqual(triggered.count, 4)
        XCTAssertEqual(lock.withLock { forwardedToHelix.count }, 2)

        manager.stop()
    }

    @MainActor
    func testMIDILearnCaptureDuplicateReassignmentAndPersistence() async {
        let defaults = makeIsolatedDefaults()
        let hw = MockMIDIHardware()
        let pedal = MIDISource(endpointRef: 12, uniqueID: 222, name: "Learn Pedal")
        hw.simulateSetupChanged(newSources: [pedal])

        let manager = MIDIManager(hardware: hw, userDefaults: defaults)
        var forwardedCount = 0
        let lock = UnfairLock()
        manager.activate()
        manager.attachAudioUnitSink { _, _, _, _ in
            lock.withLock { forwardedCount += 1 }
        }

        // Start Learn for Mute; Note Off release is ignored, CC 25 = 127 is captured without forwarding.
        manager.beginLearn(for: .mute)
        XCTAssertEqual(manager.learningAction, .mute)
        hw.simulateHardwareMessage(from: pedal, message: MIDIMessage(status: 0x81, data1: 60, data2: 0, byteCount: 3))
        hw.simulateHardwareMessage(from: pedal, message: .controlChange(channel: 2, controller: 25, value: 127))
        await waitUntil { manager.learningAction == nil }
        XCTAssertEqual(manager.controlMappings[.mute]?.displayLabel, "Ch 2 · CC 25")
        XCTAssertEqual(lock.withLock { forwardedCount }, 0)
        XCTAssertNil(manager.learnReassignedNotice)

        // Re-learn the same message onto Full-Screen Helix: automatically reassigns with notice.
        manager.beginLearn(for: .fullScreenHelix)
        hw.simulateHardwareMessage(from: pedal, message: .controlChange(channel: 2, controller: 25, value: 127))
        await waitUntil { manager.learningAction == nil }
        XCTAssertNil(manager.controlMappings[.mute])
        XCTAssertEqual(manager.controlMappings[.fullScreenHelix]?.displayLabel, "Ch 2 · CC 25")
        XCTAssertEqual(manager.learnReassignedNotice, "Moved Ch 2 · CC 25 from Output Mute.")

        // cancelLearn resumes normal forwarding.
        manager.beginLearn(for: .bypassPlugin)
        manager.cancelLearn()
        XCTAssertNil(manager.learningAction)
        hw.simulateHardwareMessage(from: pedal, message: .controlChange(channel: 2, controller: 30, value: 127))
        await waitUntil { lock.withLock { forwardedCount == 1 } }

        // Reloading from UserDefaults preserves learned mappings.
        let reloaded = MIDIManager(hardware: MockMIDIHardware(), userDefaults: defaults)
        XCTAssertEqual(reloaded.controlMappings[.fullScreenHelix]?.displayLabel, "Ch 2 · CC 25")
        XCTAssertNil(reloaded.controlMappings[.mute])

        // Diagnostics includes Pluck Control summary.
        let diag = reloaded.buildDiagnosticsSection()
        XCTAssertTrue(diag.contains("MIDI Pluck Control:"))
        XCTAssertTrue(diag.contains("Full Screen=Ch 2 · CC 25"))

        reloaded.clearAllMappings()
        XCTAssertTrue(reloaded.controlMappings.isEmpty)
        manager.stop()
    }

    @MainActor
    func testMIDILogExportFormattingIncludesHeaderAndPluckBadges() {
        let defaults = makeIsolatedDefaults()
        let manager = MIDIManager(hardware: MockMIDIHardware(), userDefaults: defaults)

        var exportedText: String?
        var exportedFilename: String?
        manager.logExporter = { text, name in
            exportedText = text
            exportedFilename = name
            return true
        }

        // Empty log does not export.
        var emptyResult = true
        manager.exportLogToTextFile { emptyResult = $0 }
        XCTAssertFalse(emptyResult)
        XCTAssertNil(exportedText)

        let entry1 = MIDIMonitorEntry(
            id: 1,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            sourceName: "M-VAVE Chocolate",
            message: .controlChange(channel: 1, controller: 69, value: 8),
            delivery: .forwarded
        )
        let entry2 = MIDIMonitorEntry(
            id: 2,
            timestamp: Date(timeIntervalSince1970: 1_700_000_001),
            sourceName: "M-VAVE Chocolate",
            message: .controlChange(channel: 1, controller: 20, value: 127),
            delivery: .pluckControl,
            matchedAction: .mute
        )
        manager.activityModel.record(entries: [entry1, entry2], shouldBlink: true)
        XCTAssertEqual(manager.activityModel.activeLEDState, .pluckAction)

        var didExport = false
        manager.exportLogToTextFile { didExport = $0 }
        XCTAssertTrue(didExport)
        XCTAssertTrue(exportedFilename?.hasPrefix("pluck-midi-log-") == true)
        XCTAssertTrue(exportedFilename?.hasSuffix(".txt") == true)
        let text = exportedText ?? ""
        XCTAssertTrue(text.contains("Pluck MIDI Log Export"))
        XCTAssertTrue(text.contains("Input: All Devices"))
        XCTAssertTrue(text.contains("Events: 2"))
        XCTAssertTrue(text.contains("Helix Next Snapshot"))
        XCTAssertTrue(text.contains("Pluck: Out Mute"))
    }

    @MainActor
    func testMIDIControlDefaultMappingsClearPersistenceAndResetToDefaults() async throws {
        let defaults = makeIsolatedDefaults()
        let hw = MockMIDIHardware()
        let pedal = MIDISource(endpointRef: 13, uniqueID: 333, name: "Default Pedal")
        hw.simulateSetupChanged(newSources: [pedal])

        let manager = MIDIManager(hardware: hw, userDefaults: defaults)

        // Fresh install loads Ch 1 CC 102-106 Toggle, consumed.
        XCTAssertEqual(manager.controlMappings[.mute]?.displayLabel, "Ch 1 · CC 102")
        XCTAssertEqual(manager.controlMappings[.inputMute]?.displayLabel, "Ch 1 · CC 106")
        XCTAssertEqual(manager.controlMappings[.fullScreenHelix]?.displayLabel, "Ch 1 · CC 103")
        XCTAssertEqual(manager.controlMappings[.toggleEngine]?.displayLabel, "Ch 1 · CC 104")
        XCTAssertEqual(manager.controlMappings[.bypassPlugin]?.displayLabel, "Ch 1 · CC 105")
        for action in PluckMIDIAction.allCases {
            XCTAssertEqual(manager.controlMappings[action]?.triggerMode, .toggle)
            XCTAssertEqual(manager.controlMappings[action]?.passThroughToHelix, false)
        }

        // Clearing persists {} so relaunch stays empty instead of snapping back to defaults.
        manager.clearAllMappings()
        XCTAssertTrue(manager.controlMappings.isEmpty)
        let afterClear = MIDIManager(hardware: MockMIDIHardware(), userDefaults: defaults)
        XCTAssertTrue(afterClear.controlMappings.isEmpty)

        // Reset to Defaults restores CC 102-105 and persists across reload.
        afterClear.resetMappingsToDefaults()
        XCTAssertEqual(afterClear.controlMappings, MIDIControlBinding.defaultMappings)
        let afterReset = MIDIManager(hardware: hw, userDefaults: defaults)
        XCTAssertEqual(afterReset.controlMappings, MIDIControlBinding.defaultMappings)

        // Verify default CC 102 triggers Mute without forwarding to Helix.
        var triggered: [(PluckMIDIAction, MIDITriggerIntent)] = []
        let lock = UnfairLock()
        var forwardedCount = 0
        afterReset.onPluckAction = { action, intent in
            triggered.append((action, intent))
        }
        afterReset.activate()
        afterReset.attachAudioUnitSink { _, _, _, _ in
            lock.withLock { forwardedCount += 1 }
        }
        hw.simulateHardwareMessage(from: pedal, message: .controlChange(channel: 1, controller: 102, value: 127))
        await waitUntil { triggered.count == 1 }
        XCTAssertEqual(triggered[0].0, .mute)
        XCTAssertEqual(triggered[0].1, .toggle)
        XCTAssertEqual(lock.withLock { forwardedCount }, 0)

        // All 5 default CCs (102-106) at value 127 trigger cleanly from Monitor Test MIDI.
        XCTAssertEqual(afterReset.sendTestMessage(.controlChange(channel: 1, controller: 102, value: 127)), .pluckControl)
        XCTAssertEqual(afterReset.sendTestMessage(.controlChange(channel: 1, controller: 106, value: 127)), .pluckControl)
        XCTAssertEqual(afterReset.sendTestMessage(.controlChange(channel: 1, controller: 103, value: 127)), .pluckControl)
        XCTAssertEqual(afterReset.sendTestMessage(.controlChange(channel: 1, controller: 104, value: 127)), .pluckControl)
        XCTAssertEqual(afterReset.sendTestMessage(.controlChange(channel: 1, controller: 105, value: 127)), .pluckControl)
        XCTAssertEqual(triggered.map { $0.0 }, [.mute, .mute, .inputMute, .fullScreenHelix, .toggleEngine, .bypassPlugin])
        XCTAssertEqual(lock.withLock { forwardedCount }, 0)

        let recentBadges = afterReset.activityModel.recentEvents.prefix(5).map(\.deliveryBadgeLabel)
        XCTAssertEqual(recentBadges, ["Pluck: Bypass", "Pluck: Engine", "Pluck: Full Screen", "Pluck: In Mute", "Pluck: Out Mute"])

        // Exact FootCtrlPlus Bluetooth UMP packets (CC 103 = 0, CC 104 = 0) trigger defaults immediately.
        let cc103Zero = try XCTUnwrap(MIDIMessage.parse(umpWord: 0x20B06700))
        let cc104Zero = try XCTUnwrap(MIDIMessage.parse(umpWord: 0x20B06800))
        hw.simulateHardwareMessage(from: pedal, message: cc103Zero)
        hw.simulateHardwareMessage(from: pedal, message: cc104Zero)
        await waitUntil { triggered.count == 8 }
        XCTAssertEqual(triggered[6].0, .fullScreenHelix)
        XCTAssertEqual(triggered[7].0, .toggleEngine)
        XCTAssertEqual(lock.withLock { forwardedCount }, 0)

        // Switching Output Mute to Press >= 64 ignores val < 64 and logs an explanatory badge.
        afterReset.setTriggerMode(.toggleHigh, for: .mute)
        XCTAssertEqual(afterReset.sendTestMessage(.controlChange(channel: 1, controller: 102, value: 2)), .pluckConsumedRelease)
        XCTAssertEqual(afterReset.activityModel.recentEvents.first?.deliveryBadgeLabel, "Ignored: Out Mute (val < 64)")
        XCTAssertEqual(triggered.count, 8)

        // Hardware momentary release (val 0) in Press >= 64 mode is also visible in Monitor.
        hw.simulateHardwareMessage(from: pedal, message: .controlChange(channel: 1, controller: 102, value: 0))
        await waitUntil {
            afterReset.activityModel.recentEvents.first?.message.data2 == 0
        }
        XCTAssertEqual(afterReset.activityModel.recentEvents.first?.deliveryBadgeLabel, "Ignored: Out Mute (val < 64)")
        afterReset.stop()
    }

    @MainActor
    func testFullScreenHelixTogglePreservesAndRestoresSidebarState() {
        let controller = LaunchFullScreenController(userDefaults: makeIsolatedDefaults())
        var sidebarCollapsed = false
        var nativeToggles = 0

        // Enter from windowed with sidebar visible -> collapses sidebar and enters full screen.
        controller.toggleFullScreenHelix(
            isSidebarCollapsed: sidebarCollapsed,
            setSidebarCollapsed: { sidebarCollapsed = $0 },
            triggerNativeFullScreenToggle: {
                nativeToggles += 1
                controller.setWindowFullScreenStateForTesting(!controller.isWindowFullScreen)
            }
        )
        XCTAssertTrue(controller.isWindowFullScreen)
        XCTAssertTrue(sidebarCollapsed)
        XCTAssertEqual(nativeToggles, 1)

        // Exit restores sidebar open.
        controller.toggleFullScreenHelix(
            isSidebarCollapsed: sidebarCollapsed,
            setSidebarCollapsed: { sidebarCollapsed = $0 },
            triggerNativeFullScreenToggle: {
                nativeToggles += 1
                controller.setWindowFullScreenStateForTesting(!controller.isWindowFullScreen)
            }
        )
        XCTAssertFalse(controller.isWindowFullScreen)
        XCTAssertFalse(sidebarCollapsed)
        XCTAssertEqual(nativeToggles, 2)

        // Enter when sidebar was already collapsed -> manual exit keeps it collapsed.
        sidebarCollapsed = true
        controller.setFullScreenHelix(
            true,
            isSidebarCollapsed: sidebarCollapsed,
            setSidebarCollapsed: { sidebarCollapsed = $0 },
            triggerNativeFullScreenToggle: {
                nativeToggles += 1
                controller.setWindowFullScreenStateForTesting(true)
            }
        )
        XCTAssertTrue(controller.isWindowFullScreen)
        XCTAssertTrue(sidebarCollapsed)
        controller.setWindowFullScreenStateForTesting(false)
        controller.handleManualFullScreenExit(setSidebarCollapsed: { sidebarCollapsed = $0 })
        XCTAssertTrue(sidebarCollapsed)

        // Explicit Follow/Hold off restores sidebar when previously open.
        sidebarCollapsed = false
        controller.setFullScreenHelix(
            true,
            isSidebarCollapsed: sidebarCollapsed,
            setSidebarCollapsed: { sidebarCollapsed = $0 },
            triggerNativeFullScreenToggle: { controller.setWindowFullScreenStateForTesting(true) }
        )
        XCTAssertTrue(sidebarCollapsed)
        controller.setFullScreenHelix(
            false,
            isSidebarCollapsed: sidebarCollapsed,
            setSidebarCollapsed: { sidebarCollapsed = $0 },
            triggerNativeFullScreenToggle: { controller.setWindowFullScreenStateForTesting(false) }
        )
        XCTAssertFalse(controller.isWindowFullScreen)
        XCTAssertFalse(sidebarCollapsed)
    }

    // MARK: - Code Review Regression Tests

    func testRealTimeMonoResamplerUpsampleAndDownsample() throws {
        let cases: [(src: Float64, dst: Float64)] = [
            (44100.0, 48000.0),
            (48000.0, 44100.0)
        ]

        for testCase in cases {
            let resampler = try RealTimeMonoResampler(
                sourceSampleRate: testCase.src,
                targetSampleRate: testCase.dst,
                maxInputFrames: 512
            )
            let inputFrames = 256
            let dcValue: Float = 0.5
            let input = [Float](repeating: dcValue, count: inputFrames)
            var collected: [Float] = []

            for _ in 0..<6 {
                input.withUnsafeBufferPointer { ptr in
                    resampler.process(input: ptr.baseAddress!, frameCount: UInt32(inputFrames)) { outPtr, outCount in
                        collected.append(contentsOf: UnsafeBufferPointer(start: outPtr, count: outCount))
                    }
                }
            }

            let expectedTotal = Double(inputFrames * 6) * (testCase.dst / testCase.src)
            XCTAssertGreaterThan(Double(collected.count), expectedTotal * 0.9)
            XCTAssertLessThan(Double(collected.count), expectedTotal * 1.1)
            XCTAssertEqual(collected.last ?? 0.0, dcValue, accuracy: 0.02, "Failed steady-state DC for \(testCase.src) -> \(testCase.dst)")
        }
    }

    @MainActor
    func testMIDILearnCancelRaceReArmRaceAndRingOverflow() async {
        let defaults = makeIsolatedDefaults()
        let hw = MockMIDIHardware()
        let pedal = MIDISource(endpointRef: 41, uniqueID: 4100, name: "Race Pedal")
        hw.simulateSetupChanged(newSources: [pedal])

        let manager = MIDIManager(hardware: hw, userDefaults: defaults)
        manager.activate()

        // 1. Capture followed by cancelLearn() before main-thread drain must discard stale capture.
        manager.beginLearn(for: .mute)
        hw.simulateHardwareMessage(from: pedal, message: .controlChange(channel: 4, controller: 77, value: 127))
        manager.cancelLearn()
        try? await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertNil(manager.learningAction)
        XCTAssertEqual(manager.controlMappings[.mute]?.displayLabel, "Ch 1 · CC 102")

        // 2. Capture followed immediately by re-arming Learn on another action must not overwrite or abort the new session.
        manager.beginLearn(for: .mute)
        hw.simulateHardwareMessage(from: pedal, message: .controlChange(channel: 4, controller: 78, value: 127))
        manager.beginLearn(for: .bypassPlugin)
        try? await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(manager.learningAction, .bypassPlugin)
        XCTAssertEqual(manager.controlMappings[.mute]?.displayLabel, "Ch 1 · CC 102")

        // 3. Overflowing the 64-slot ring buffer immediately after a Learn capture must still complete Learn cleanly.
        hw.simulateHardwareMessage(from: pedal, message: .controlChange(channel: 5, controller: 81, value: 127))
        for i in 0..<100 {
            hw.simulateHardwareMessage(from: pedal, message: .controlChange(channel: 5, controller: 1, value: UInt8(i % 128)))
        }
        await waitUntil { manager.learningAction == nil }
        XCTAssertEqual(manager.controlMappings[.bypassPlugin]?.displayLabel, "Ch 5 · CC 81")

        manager.stop()
    }

    func testMIDIMonitorIgnoredBadgeDistinguishesNoteOffAndUnsupported() {
        let ccEntry = MIDIMonitorEntry(
            id: 1,
            timestamp: Date(),
            sourceName: "Pedal",
            message: .controlChange(channel: 1, controller: 102, value: 0),
            delivery: .pluckConsumedRelease,
            matchedAction: .mute
        )
        XCTAssertEqual(ccEntry.deliveryBadgeLabel, "Ignored: Out Mute (val < 64)")

        let noteOffEntry = MIDIMonitorEntry(
            id: 2,
            timestamp: Date(),
            sourceName: "Pedal",
            message: MIDIMessage(status: 0x80, data1: 60, data2: 127, byteCount: 3),
            delivery: .pluckConsumedRelease,
            matchedAction: .mute
        )
        XCTAssertEqual(noteOffEntry.deliveryBadgeLabel, "Ignored: Out Mute (Note Off)")

        let pitchBendEntry = MIDIMonitorEntry(
            id: 3,
            timestamp: Date(),
            sourceName: "Pedal",
            message: MIDIMessage(status: 0xE0, data1: 0, data2: 64, byteCount: 3),
            delivery: .pluckConsumedRelease,
            matchedAction: .mute
        )
        XCTAssertEqual(pitchBendEntry.deliveryBadgeLabel, "Ignored: Out Mute (unsupported)")
    }

    @MainActor
    func testMIDIControlBindingCodableClampsAndDeduplicates() throws {
        let corruptJSON = """
        {
          "mute": { "channel": 99, "kind": "controlChange", "number": 200, "triggerMode": "toggle", "passThroughToHelix": false },
          "bypassPlugin": { "channel": 16, "kind": "controlChange", "number": 72, "triggerMode": "toggle", "passThroughToHelix": false },
          "inputMute": { "channel": 0, "kind": "controlChange", "number": 10, "triggerMode": "toggle", "passThroughToHelix": false }
        }
        """.data(using: .utf8)!

        let defaults = makeIsolatedDefaults()
        defaults.set(corruptJSON, forKey: "pluck.midiControlMappings")

        let manager = MIDIManager(hardware: MockMIDIHardware(), userDefaults: defaults)
        // mute clamps channel 99 -> 16 and number 200 & 0x7F -> 72; duplicate bypassPlugin is dropped.
        XCTAssertEqual(manager.controlMappings[.mute]?.channel, 16)
        XCTAssertEqual(manager.controlMappings[.mute]?.number, 72)
        XCTAssertNil(manager.controlMappings[.bypassPlugin])
        // inputMute clamps channel 0 -> 1.
        XCTAssertEqual(manager.controlMappings[.inputMute]?.channel, 1)
        XCTAssertEqual(manager.controlMappings[.inputMute]?.number, 10)
    }

    @MainActor
    func testPluginSwitchFailedRelaunchRollsBackAndStoppedSwitchDoesNotPromptResume() async {
        let defaults = makeIsolatedDefaults()
        defaults.set(SupportedPlugin.helixStadiumNative.rawValue, forKey: "pluck.selectedPlugin")

        let backend = MockAudioBackend()
        backend.componentAvailable = true
        backend.returnsStandInUnit = true

        let manager = AudioEngineManager(
            hardware: MockAudioHardware(devices: []),
            backend: backend,
            userDefaults: defaults,
            stateDirectoryURL: makeStateDirectory()
        )
        manager.relaunchHandler = { false }
        manager.activate()
        await waitUntil { manager.pluginLoadedInProcess == .helixStadiumNative }

        // Failed relaunch must restore selectedPlugin + UserDefaults and surface error.
        manager.selectPlugin(.helixNative)
        XCTAssertEqual(manager.selectedPlugin, .helixStadiumNative)
        XCTAssertEqual(defaults.string(forKey: "pluck.selectedPlugin"), SupportedPlugin.helixStadiumNative.rawValue)
        XCTAssertFalse(defaults.bool(forKey: StartupPreferenceKeys.suppressAutoStartOnNextLaunch))
        XCTAssertFalse(defaults.bool(forKey: StartupPreferenceKeys.stoppedFromLiveOnPluginSwitch))
        XCTAssertTrue(manager.engineState.isError)

        // Successful relaunch while STOPPED sets stoppedFromLiveOnPluginSwitch = false, so next launch does NOT prompt resume.
        manager.relaunchHandler = { true }
        manager.selectPlugin(.helixNative)
        XCTAssertEqual(manager.selectedPlugin, .helixNative)
        XCTAssertTrue(defaults.bool(forKey: StartupPreferenceKeys.suppressAutoStartOnNextLaunch))
        XCTAssertFalse(defaults.bool(forKey: StartupPreferenceKeys.stoppedFromLiveOnPluginSwitch))

        let relaunchedBackend = MockAudioBackend()
        relaunchedBackend.componentAvailable = true
        relaunchedBackend.returnsStandInUnit = true
        let relaunched = AudioEngineManager(
            hardware: MockAudioHardware(devices: []),
            backend: relaunchedBackend,
            userDefaults: defaults,
            stateDirectoryURL: makeStateDirectory()
        )
        relaunched.activate()
        await waitUntil { relaunched.loadedPlugin == .helixNative }
        XCTAssertEqual(relaunched.engineState, .ready(.helixNative, stoppedForSwitch: false))
        manager.stopEngineSynchronouslyForTermination()
        relaunched.stopEngineSynchronouslyForTermination()
    }

    @MainActor
    func testAudioEngineManagerCorruptBufferSizeDefaultIsClamped() {
        let defaults = makeIsolatedDefaults()
        defaults.set(Int.max, forKey: "pluck.selectedBufferSize")
        let manager = AudioEngineManager(
            hardware: MockAudioHardware(devices: []),
            backend: MockAudioBackend(),
            userDefaults: defaults,
            stateDirectoryURL: makeStateDirectory()
        )
        XCTAssertEqual(manager.selectedBufferSize, 4096)
    }

    @MainActor
    func testFullScreenHelixMidTransitionToggleAndPreExistingFullScreen() {
        let controller = LaunchFullScreenController(userDefaults: makeIsolatedDefaults())
        var sidebarCollapsed = false
        var nativeToggles = 0

        // 1. Toggle ON, start native transition, then release (OFF) mid-animation: must reconcile and exit when animation finishes.
        controller.setFullScreenHelix(
            true,
            isSidebarCollapsed: sidebarCollapsed,
            setSidebarCollapsed: { sidebarCollapsed = $0 },
            triggerNativeFullScreenToggle: {
                nativeToggles += 1
                controller.beginTransitionForTesting()
            }
        )
        XCTAssertTrue(sidebarCollapsed)
        XCTAssertEqual(nativeToggles, 1)

        controller.setFullScreenHelix(
            false,
            isSidebarCollapsed: sidebarCollapsed,
            setSidebarCollapsed: { sidebarCollapsed = $0 },
            triggerNativeFullScreenToggle: { nativeToggles += 1 }
        )
        // Transition finished entering full screen -> pending OFF reconciles immediately.
        controller.endTransitionForTesting(
            isFullScreen: true,
            isSidebarCollapsed: sidebarCollapsed,
            setSidebarCollapsed: { sidebarCollapsed = $0 },
            triggerNativeFullScreenToggle: {
                nativeToggles += 1
                controller.setWindowFullScreenStateForTesting(false)
            }
        )
        XCTAssertFalse(controller.isWindowFullScreen)
        XCTAssertFalse(sidebarCollapsed)
        XCTAssertEqual(nativeToggles, 2)

        // 2. Pre-existing native full screen with visible sidebar: toggling Full-Screen Helix OFF must stay in full screen and restore sidebar.
        controller.setWindowFullScreenStateForTesting(true)
        sidebarCollapsed = false
        nativeToggles = 0
        controller.setFullScreenHelix(
            true,
            isSidebarCollapsed: sidebarCollapsed,
            setSidebarCollapsed: { sidebarCollapsed = $0 },
            triggerNativeFullScreenToggle: { nativeToggles += 1 }
        )
        XCTAssertTrue(controller.isWindowFullScreen)
        XCTAssertTrue(sidebarCollapsed)
        XCTAssertEqual(nativeToggles, 0)

        controller.setFullScreenHelix(
            false,
            isSidebarCollapsed: sidebarCollapsed,
            setSidebarCollapsed: { sidebarCollapsed = $0 },
            triggerNativeFullScreenToggle: { nativeToggles += 1 }
        )
        XCTAssertTrue(controller.isWindowFullScreen)
        XCTAssertFalse(sidebarCollapsed)
        XCTAssertEqual(nativeToggles, 0)
    }

    @MainActor
    func testAUViewRepresentableFittedFrameGeometry() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let current = NSRect(x: 100, y: 200, width: 1000, height: 600)
        let fitted = AUViewRepresentable.computeFittedFrame(
            currentFrame: current,
            currentContentSize: NSSize(width: 1000, height: 560),
            chromeSize: NSSize(width: 0, height: 40),
            nativeSize: NSSize(width: 1280, height: 720),
            minimumEditorSize: CGSize(width: 853, height: 600),
            sidebarWidth: 257,
            visibleFrame: screen
        )
        // Clamped to 1440x900 screen, top edge pinned at y=800 (clamped >= 0).
        XCTAssertEqual(fitted?.width, 1440)
        XCTAssertEqual(fitted?.height, 760)
        XCTAssertEqual(fitted?.minX, 0)
        XCTAssertEqual(fitted?.maxY, 800)

        // Negligible delta returns nil.
        let unchanged = AUViewRepresentable.computeFittedFrame(
            currentFrame: NSRect(x: 0, y: 0, width: 1200, height: 700),
            currentContentSize: NSSize(width: 1200, height: 660),
            chromeSize: NSSize(width: 0, height: 40),
            nativeSize: NSSize(width: 943, height: 660),
            minimumEditorSize: CGSize(width: 853, height: 600),
            sidebarWidth: 257,
            visibleFrame: screen
        )
        XCTAssertNil(unchanged)
    }

    @MainActor
    func testStopEngineSynchronouslyForTerminationIsIdempotent() async {
        let hw = MockAudioHardware(devices: [])
        let backend = MockAudioBackend()
        backend.componentAvailable = true
        backend.returnsStandInUnit = true
        let manager = AudioEngineManager(
            hardware: hw,
            backend: backend,
            userDefaults: makeIsolatedDefaults(),
            stateDirectoryURL: makeStateDirectory()
        )
        manager.activate()
        await waitUntil { manager.activeUnit != nil }
        let stopsBefore = backend.stopCount

        manager.stopEngineSynchronouslyForTermination()
        let stopsAfterFirst = backend.stopCount
        manager.stopEngineSynchronouslyForTermination()

        XCTAssertEqual(stopsAfterFirst, stopsBefore + 1)
        XCTAssertEqual(backend.stopCount, stopsAfterFirst)
    }

    // MARK: - Opt-in Real Hardware Tests

    func testCoreAudioDeviceFetching() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["PLUCK_RUN_HARDWARE_TESTS"] == "1",
            "Set PLUCK_RUN_HARDWARE_TESTS=1 to run live CoreAudio hardware tests."
        )
        let devices = CoreAudioHelper.getAllDevices()
        XCTAssertFalse(devices.isEmpty)
        for dev in devices {
            XCTAssertFalse(dev.name.isEmpty)
            XCTAssertFalse(dev.uid.isEmpty)
        }
    }
}
