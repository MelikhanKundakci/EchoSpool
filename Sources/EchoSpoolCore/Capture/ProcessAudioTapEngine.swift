import CEchoSpoolRT
import CoreAudio
import Foundation

public enum ProcessTapError: Error, LocalizedError {
    case tapCreationFailed(OSStatus)
    case aggregateDeviceFailed(OSStatus)
    case ioProcCreationFailed(OSStatus)
    case startFailed(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .tapCreationFailed(let s): return "Core Audio Process Tap failed (OSStatus \(s))."
        case .aggregateDeviceFailed(let s): return "Aggregate audio device creation failed (OSStatus \(s))."
        case .ioProcCreationFailed(let s): return "Audio IOProc creation failed (OSStatus \(s))."
        case .startFailed(let s): return "Audio device start failed (OSStatus \(s))."
        }
    }
}

public enum TapTarget: Hashable, Sendable {
    case processes([AudioObjectID])
    case globalExcluding([AudioObjectID])
}

/// Manages a single Core Audio Process Tap (`CATapDescription` + private Aggregate Device),
/// a real-time-safe C11 SPSC queue fed by `es_coreaudio_ioproc`, and a background consumer
/// that resamples to 16 kHz Mono Float32 into an `AudioRingBuffer`.
public final class ProcessAudioTapEngine: @unchecked Sendable {
    public let streamID: AudioStreamID
    public let ringBuffer: AudioRingBuffer

    private let consumerQueue: DispatchQueue
    private let spscRing: LockFreeSPSCRing
    private let resampler: AudioResampler
    private var ioContext: OpaquePointer?

    private var tapID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateDeviceID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var drainTimer: DispatchSourceTimer?
    private var scratchBuffer = [Float](repeating: 0, count: 8_192)
    private var sourceSampleRate: Double = 48_000
    private var isStarted = false

    public private(set) var target: TapTarget
    public var isRunningOutputObserved: Bool = false

    public init(streamID: AudioStreamID, target: TapTarget, bufferDurationSeconds: Int) {
        self.streamID = streamID
        self.target = target
        self.ringBuffer = AudioRingBuffer(durationSeconds: bufferDurationSeconds)
        self.spscRing = LockFreeSPSCRing(minCapacitySamples: 131_072)
        self.resampler = AudioResampler(sourceSampleRate: 48_000, targetSampleRate: 16_000)
        self.consumerQueue = DispatchQueue(label: "com.melikhankundakci.echospool.tapConsumer.\(streamID.stableKey)", qos: .userInitiated)
    }

    deinit {
        stop()
    }

    public func start() throws {
        try consumerQueue.sync {
            if isStarted { return }
            try startLocked()
        }
    }

    public func stop() {
        consumerQueue.sync {
            stopLocked()
        }
    }

    public func restart(with newTarget: TapTarget) throws {
        try consumerQueue.sync {
            stopLocked()
            self.target = newTarget
            try startLocked()
        }
    }

    public func setPaused(_ paused: Bool) {
        if let ctx = ioContext {
            es_ioproc_set_paused(ctx, paused)
        }
    }

    public func resizeBuffer(durationSeconds: Int) {
        ringBuffer.resize(durationSeconds: durationSeconds)
    }

    public func wipeBuffer() {
        spscRing.resetAndWipe()
        ringBuffer.wipe()
        if let ctx = ioContext {
            es_ioproc_reset_counters(ctx)
        }
    }

    /// Detects silent zero-filled PCM while a tapped process is actively producing output,
    /// which indicates macOS "System Audio Recording Only" permission was denied.
    public var hasSilentZeroPermissionWarning: Bool {
        guard isRunningOutputObserved, let ctx = ioContext else { return false }
        let total = es_ioproc_total_frames(ctx)
        let zeroRun = es_ioproc_consecutive_zero_frames(ctx)
        let threshold = UInt64(max(16_000, sourceSampleRate * 2.0))
        return total >= threshold && zeroRun >= threshold
    }

    // MARK: - Core Audio Setup / Teardown

    private func startLocked() throws {
        let tapDesc: CATapDescription
        switch target {
        case .processes(let ids):
            tapDesc = CATapDescription(stereoMixdownOfProcesses: ids)
        case .globalExcluding(let excludedIDs):
            tapDesc = CATapDescription(stereoGlobalTapButExcludeProcesses: excludedIDs)
        }

        let tapUUID = UUID()
        tapDesc.uuid = tapUUID
        tapDesc.name = "EchoSpool Tap \(streamID.stableKey)"
        tapDesc.isPrivate = true
        tapDesc.muteBehavior = .unmuted

        var createdTap = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(tapDesc, &createdTap)
        guard tapStatus == noErr, createdTap != AudioObjectID(kAudioObjectUnknown) else {
            throw ProcessTapError.tapCreationFailed(tapStatus)
        }
        self.tapID = createdTap

        let tapFormat = readTapStreamFormat(tapID: createdTap)
        let channels = max(1, tapFormat?.mChannelsPerFrame ?? 2)
        let tapRate = (tapFormat?.mSampleRate ?? 0) > 0 ? tapFormat!.mSampleRate : 48_000.0

        var subTapDict: [String: Any] = [
            kAudioSubTapUIDKey: tapUUID.uuidString,
            kAudioSubTapDriftCompensationKey: true,
        ]
        subTapDict[kAudioSubTapDriftCompensationQualityKey] = kAudioAggregateDriftCompensationMaxQuality

        let baseAggDesc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "EchoSpool Agg \(streamID.stableKey)",
            kAudioAggregateDeviceUIDKey: "com.melikhankundakci.echospool.agg.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [subTapDict],
        ]

        var createdAgg = AudioObjectID(kAudioObjectUnknown)
        var aggStatus = AudioHardwareCreateAggregateDevice(baseAggDesc as CFDictionary, &createdAgg)

        // Fallback with explicit default output sub-device + clock if tap-only aggregate fails on a driver configuration
        if (aggStatus != noErr || createdAgg == AudioObjectID(kAudioObjectUnknown)),
           let outputUID = AudioProcessDiscovery.defaultOutputDeviceUID()
        {
            var fallbackDesc = baseAggDesc
            fallbackDesc[kAudioAggregateDeviceUIDKey] = "com.melikhankundakci.echospool.agg.\(UUID().uuidString)"
            fallbackDesc[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: outputUID]]
            fallbackDesc[kAudioAggregateDeviceMainSubDeviceKey] = outputUID
            fallbackDesc[kAudioAggregateDeviceClockDeviceKey] = outputUID
            aggStatus = AudioHardwareCreateAggregateDevice(fallbackDesc as CFDictionary, &createdAgg)
        }

        guard aggStatus == noErr, createdAgg != AudioObjectID(kAudioObjectUnknown) else {
            AudioHardwareDestroyProcessTap(createdTap)
            self.tapID = AudioObjectID(kAudioObjectUnknown)
            throw ProcessTapError.aggregateDeviceFailed(aggStatus)
        }
        self.aggregateDeviceID = createdAgg

        let deviceFormat = readAggregateInputFormat(deviceID: createdAgg)
        let actualRate = (deviceFormat?.mSampleRate ?? 0) > 0 ? deviceFormat!.mSampleRate : tapRate
        let actualChannels = max(1, deviceFormat?.mChannelsPerFrame ?? channels)
        self.sourceSampleRate = actualRate
        resampler.updateSourceSampleRate(actualRate)

        guard let ctx = es_ioproc_context_create(spscRing.rawPointer, actualChannels) else {
            teardownHALObjectsLocked()
            throw ProcessTapError.ioProcCreationFailed(-1)
        }
        self.ioContext = ctx

        var createdIOProcID: AudioDeviceIOProcID?
        let ioStatus = AudioDeviceCreateIOProcID(
            createdAgg,
            es_coreaudio_ioproc,
            UnsafeMutableRawPointer(ctx),
            &createdIOProcID
        )
        guard ioStatus == noErr, let createdIOProcID else {
            teardownHALObjectsLocked()
            throw ProcessTapError.ioProcCreationFailed(ioStatus)
        }
        self.ioProcID = createdIOProcID

        let startStatus = AudioDeviceStart(createdAgg, createdIOProcID)
        guard startStatus == noErr else {
            teardownHALObjectsLocked()
            throw ProcessTapError.startFailed(startStatus)
        }

        startDrainTimerLocked()
        isStarted = true
    }

    private func stopLocked() {
        drainTimer?.cancel()
        drainTimer = nil
        teardownHALObjectsLocked()
        spscRing.resetAndWipe()
        isStarted = false
    }

    private func teardownHALObjectsLocked() {
        if aggregateDeviceID != AudioObjectID(kAudioObjectUnknown), let ioProcID {
            AudioDeviceStop(aggregateDeviceID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateDeviceID, ioProcID)
            self.ioProcID = nil
        }
        if aggregateDeviceID != AudioObjectID(kAudioObjectUnknown) {
            AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != AudioObjectID(kAudioObjectUnknown) {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
        if let ctx = ioContext {
            es_ioproc_context_destroy(ctx)
            ioContext = nil
        }
    }

    private func startDrainTimerLocked() {
        drainTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: consumerQueue)
        timer.schedule(deadline: .now() + .milliseconds(40), repeating: .milliseconds(40))
        timer.setEventHandler { [weak self] in
            self?.drainSPSCLocked()
        }
        timer.resume()
        drainTimer = timer
    }

    private func drainSPSCLocked() {
        while true {
            let available = spscRing.availableRead
            if available == 0 { break }
            let toRead = min(available, scratchBuffer.count)
            let readCount = spscRing.read(into: &scratchBuffer, maxCount: toRead)
            if readCount <= 0 { break }
            let chunk = Array(scratchBuffer[0..<readCount])
            let resampled = resampler.resample(chunk)
            if !resampled.isEmpty {
                ringBuffer.append(resampled)
            }
        }
    }

    private func readTapStreamFormat(tapID: AudioObjectID) -> AudioStreamBasicDescription? {
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(tapID, &addr, 0, nil, &size, &format)
        return status == noErr ? format : nil
    }

    private func readAggregateInputFormat(deviceID: AudioObjectID) -> AudioStreamBasicDescription? {
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &format)
        return status == noErr ? format : nil
    }
}
