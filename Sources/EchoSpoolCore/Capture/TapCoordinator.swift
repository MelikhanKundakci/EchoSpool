import AppKit
import Combine
import CoreAudio
import Foundation

public struct GroupedAudioApp: Identifiable, Equatable, Sendable {
    public var id: AudioStreamID { streamID }
    public let streamID: AudioStreamID
    public let bundleID: String
    public let name: String
    public let processObjectIDs: [AudioObjectID]
    public let primaryPID: pid_t
    public let isRunningOutput: Bool
    public let iconPNGData: Data?

    public init(
        bundleID: String,
        name: String,
        processObjectIDs: [AudioObjectID],
        primaryPID: pid_t,
        isRunningOutput: Bool,
        iconPNGData: Data?
    ) {
        self.streamID = .app(bundleID: bundleID, pid: 0)
        self.bundleID = bundleID
        self.name = name
        self.processObjectIDs = processObjectIDs.sorted()
        self.primaryPID = primaryPID
        self.isRunningOutput = isRunningOutput
        self.iconPNGData = iconPNGData
    }
}

public struct TapSelectionPlan: Equatable, Sendable {
    public let perAppTargets: [GroupedAudioApp]
    public let globalExcludedObjectIDs: [AudioObjectID]
    public let usesGlobalTap: Bool

    public init(
        perAppTargets: [GroupedAudioApp],
        globalExcludedObjectIDs: [AudioObjectID],
        usesGlobalTap: Bool
    ) {
        self.perAppTargets = perAppTargets
        self.globalExcludedObjectIDs = globalExcludedObjectIDs
        self.usesGlobalTap = usesGlobalTap
    }
}

/// Pure, unit-testable planner deciding which grouped apps should have active taps
/// for a given `CaptureMode`, system-sound filter, ignore-list, pinned-list, and concurrency cap.
public enum TapSelectionPlanner {
    public static func groupProcesses(_ discovered: [DiscoveredAudioProcess]) -> [GroupedAudioApp] {
        var grouped: [String: [DiscoveredAudioProcess]] = [:]
        for proc in discovered {
            grouped[proc.bundleID, default: []].append(proc)
        }

        return grouped.compactMap { bundleID, items in
            guard let first = items.first else { return nil }
            let anyRunning = items.contains(where: \.isRunningOutput)
            let bestName = items.first(where: { !$0.name.isEmpty })?.name ?? first.name
            let bestIcon = items.compactMap(\.iconPNGData).first
            return GroupedAudioApp(
                bundleID: bundleID,
                name: bestName,
                processObjectIDs: items.map(\.processObjectID),
                primaryPID: first.pid,
                isRunningOutput: anyRunning,
                iconPNGData: bestIcon
            )
        }
    }

    public static func plan(
        discovered: [DiscoveredAudioProcess],
        existingKeys: Set<AudioStreamID>,
        lastActiveByKey: [AudioStreamID: Date],
        mode: CaptureMode,
        ignoredBundleIDs: Set<String>,
        pinnedBundleIDs: Set<String>,
        maxConcurrentApps: Int,
        ignoreSystemSounds: Bool = true
    ) -> TapSelectionPlan {
        switch mode {
        case .globalMixdown:
            let excluded = discovered
                .filter { proc in
                    ignoredBundleIDs.contains(proc.bundleID) || (ignoreSystemSounds && proc.isSystemSound)
                }
                .map(\.processObjectID)
            return TapSelectionPlan(perAppTargets: [], globalExcludedObjectIDs: excluded, usesGlobalTap: true)

        case .pinnedApps:
            let filtered = discovered.filter { proc in
                !(ignoreSystemSounds && proc.isSystemSound)
            }
            let apps = groupProcesses(filtered).filter { app in
                let matchesPinned = pinnedBundleIDs.contains { pinned in
                    app.bundleID.caseInsensitiveCompare(pinned) == .orderedSame
                        || app.bundleID.lowercased().hasPrefix(pinned.lowercased() + ".")
                }
                return matchesPinned && !ignoredBundleIDs.contains(app.bundleID)
            }
            let sorted = apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return TapSelectionPlan(
                perAppTargets: Array(sorted.prefix(max(1, maxConcurrentApps))),
                globalExcludedObjectIDs: [],
                usesGlobalTap: false
            )

        case .autoPerApp:
            let filtered = discovered.filter { proc in
                !(ignoreSystemSounds && proc.isSystemSound) && !ignoredBundleIDs.contains(proc.bundleID)
            }
            let apps = groupProcesses(filtered)
            let candidates = apps.filter { $0.isRunningOutput || existingKeys.contains($0.streamID) }
            let sorted = candidates.sorted { lhs, rhs in
                if lhs.isRunningOutput != rhs.isRunningOutput {
                    return lhs.isRunningOutput && !rhs.isRunningOutput
                }
                let lhsDate = lastActiveByKey[lhs.streamID] ?? .distantPast
                let rhsDate = lastActiveByKey[rhs.streamID] ?? .distantPast
                if lhsDate != rhsDate {
                    return lhsDate > rhsDate
                }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
            return TapSelectionPlan(
                perAppTargets: Array(sorted.prefix(max(1, maxConcurrentApps))),
                globalExcludedObjectIDs: [],
                usesGlobalTap: false
            )
        }
    }
}

/// Coordinates per-app Core Audio Process Taps, optional global mixdown, optional Mic channel,
/// live RAM metrics, default output device changes, and sleep/quit zero-fill wiping.
@MainActor
public final class TapCoordinator: ObservableObject {
    @Published public private(set) var activeStreams: [AudioStreamInfo] = []
    @Published public private(set) var discoveredProcesses: [DiscoveredAudioProcess] = []
    @Published public private(set) var totalRAMBytes: Int = 0
    @Published public private(set) var isPaused: Bool = false
    @Published public private(set) var hasPermissionWarning: Bool = false
    @Published public private(set) var lastErrorMessage: String?

    public var onBuffersWiped: (() -> Void)?

    private let settings: SettingsStore
    private let discovery: AudioProcessDiscovery
    private var tapEngines: [AudioStreamID: ProcessAudioTapEngine] = [:]
    private var engineMetadata: [AudioStreamID: GroupedAudioApp] = [:]
    private var micEngine: MicCaptureEngine?
    private var metricsTimer: Timer?
    private var cancellables: Set<AnyCancellable> = []
    private var sleepObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?
    private var isStarted = false

    public init(settings: SettingsStore, discovery: AudioProcessDiscovery = AudioProcessDiscovery()) {
        self.settings = settings
        self.discovery = discovery
        observeSettings()
        observeLifecycleNotifications()
    }

    deinit {
        if let sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver) }
        if let terminateObserver { NotificationCenter.default.removeObserver(terminateObserver) }
        metricsTimer?.invalidate()
        discovery.stopMonitoring()
    }

    public func start() {
        guard !isStarted else { return }
        isStarted = true

        discovery.onProcessesChanged = { [weak self] processes in
            Task { @MainActor in
                self?.handleProcessesUpdated(processes)
            }
        }
        discovery.onDefaultOutputDeviceChanged = { [weak self] in
            Task { @MainActor in
                self?.reattachAllTapsPreservingBuffers()
            }
        }
        discovery.startMonitoring()
        reconcileMicEngine()

        metricsTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshStreamMetrics()
            }
        }
    }

    public func stop() {
        isStarted = false
        metricsTimer?.invalidate()
        metricsTimer = nil
        discovery.stopMonitoring()
        wipeAllBuffers()
        for (_, engine) in tapEngines {
            engine.stop()
        }
        tapEngines.removeAll()
        engineMetadata.removeAll()
        micEngine?.stop()
        micEngine = nil
        refreshStreamMetrics()
    }

    public func setPaused(_ paused: Bool) {
        isPaused = paused
        for (_, engine) in tapEngines {
            engine.setPaused(paused)
        }
        micEngine?.setPaused(paused)
    }

    public func togglePaused() {
        setPaused(!isPaused)
    }

    public func wipeAllBuffers() {
        for (_, engine) in tapEngines {
            engine.wipeBuffer()
        }
        micEngine?.wipeBuffer()
        onBuffersWiped?()
        refreshStreamMetrics()
    }

    public func snapshot(streamID: AudioStreamID, lastSeconds: TimeInterval) -> [Float] {
        switch streamID {
        case .microphone:
            return micEngine?.ringBuffer.snapshot(lastSeconds: lastSeconds) ?? []
        case .app, .globalSystem:
            return tapEngines[streamID]?.ringBuffer.snapshot(lastSeconds: lastSeconds) ?? []
        }
    }

    public func snapshotMicrophone(lastSeconds: TimeInterval) -> [Float] {
        micEngine?.ringBuffer.snapshot(lastSeconds: lastSeconds) ?? []
    }

    public var mostRecentlyActiveStreamID: AudioStreamID? {
        let nonMic = activeStreams.filter { $0.id != .microphone }
        if let speaking = nonMic.filter(\.isSpeechActive).max(by: { $0.rmsLevel < $1.rmsLevel }) {
            return speaking.id
        }
        if let recent = nonMic.max(by: { $0.lastActiveDate < $1.lastActiveDate }),
           recent.lastActiveDate > .distantPast
        {
            return recent.id
        }
        return activeStreams.first?.id
    }

    // MARK: - Private Coordination

    private func observeSettings() {
        Publishers.CombineLatest4(
            settings.$captureMode,
            settings.$ignoredBundleIDs,
            settings.$pinnedBundleIDs,
            settings.$maxConcurrentApps
        )
        .dropFirst()
        .sink { [weak self] _, _, _, _ in
            Task { @MainActor in
                self?.reconcileTaps()
            }
        }
        .store(in: &cancellables)

        settings.$ignoreSystemSounds
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.reconcileTaps()
                }
            }
            .store(in: &cancellables)

        settings.$bufferDuration
            .dropFirst()
            .sink { [weak self] newDuration in
                Task { @MainActor in
                    self?.resizeAllBuffers(seconds: newDuration.seconds)
                }
            }
            .store(in: &cancellables)

        settings.$micEnabled
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.reconcileMicEngine()
                }
            }
            .store(in: &cancellables)
    }

    private func observeLifecycleNotifications() {
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.wipeAllBuffers()
            }
        }

        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.wipeAllBuffers()
            }
        }
    }

    private func handleProcessesUpdated(_ processes: [DiscoveredAudioProcess]) {
        discoveredProcesses = processes
        reconcileTaps()
    }

    private func reconcileTaps() {
        guard isStarted else { return }

        var lastActiveMap: [AudioStreamID: Date] = [:]
        for (id, eng) in tapEngines {
            lastActiveMap[id] = eng.ringBuffer.lastActiveDate
        }

        let plan = TapSelectionPlanner.plan(
            discovered: discoveredProcesses,
            existingKeys: Set(tapEngines.keys),
            lastActiveByKey: lastActiveMap,
            mode: settings.captureMode,
            ignoredBundleIDs: Set(settings.ignoredBundleIDs),
            pinnedBundleIDs: Set(settings.pinnedBundleIDs),
            maxConcurrentApps: settings.maxConcurrentApps,
            ignoreSystemSounds: settings.ignoreSystemSounds
        )

        if plan.usesGlobalTap {
            for key in tapEngines.keys where key != .globalSystem {
                tapEngines[key]?.stop()
                tapEngines.removeValue(forKey: key)
                engineMetadata.removeValue(forKey: key)
            }

            let target = TapTarget.globalExcluding(plan.globalExcludedObjectIDs)
            if let existing = tapEngines[.globalSystem] {
                if existing.target != target {
                    do {
                        try existing.restart(with: target)
                        existing.setPaused(isPaused)
                    } catch {
                        lastErrorMessage = error.localizedDescription
                    }
                }
                existing.isRunningOutputObserved = discoveredProcesses.contains(where: \.isRunningOutput)
            } else {
                let engine = ProcessAudioTapEngine(
                    streamID: .globalSystem,
                    target: target,
                    bufferDurationSeconds: settings.bufferDuration.seconds
                )
                engine.isRunningOutputObserved = discoveredProcesses.contains(where: \.isRunningOutput)
                do {
                    try engine.start()
                    engine.setPaused(isPaused)
                    tapEngines[.globalSystem] = engine
                    lastErrorMessage = nil
                } catch {
                    lastErrorMessage = error.localizedDescription
                }
            }
        } else {
            if let global = tapEngines.removeValue(forKey: .globalSystem) {
                global.stop()
            }

            let desiredByID = Dictionary(uniqueKeysWithValues: plan.perAppTargets.map { ($0.streamID, $0) })

            for existingID in Array(tapEngines.keys) where desiredByID[existingID] == nil {
                tapEngines[existingID]?.stop()
                tapEngines.removeValue(forKey: existingID)
                engineMetadata.removeValue(forKey: existingID)
            }

            for (streamID, app) in desiredByID {
                engineMetadata[streamID] = app
                let newTarget = TapTarget.processes(app.processObjectIDs)
                if let existing = tapEngines[streamID] {
                    existing.isRunningOutputObserved = app.isRunningOutput
                    if existing.target != newTarget {
                        do {
                            try existing.restart(with: newTarget)
                            existing.setPaused(isPaused)
                        } catch {
                            lastErrorMessage = error.localizedDescription
                        }
                    }
                } else {
                    let engine = ProcessAudioTapEngine(
                        streamID: streamID,
                        target: newTarget,
                        bufferDurationSeconds: settings.bufferDuration.seconds
                    )
                    engine.isRunningOutputObserved = app.isRunningOutput
                    do {
                        try engine.start()
                        engine.setPaused(isPaused)
                        tapEngines[streamID] = engine
                        lastErrorMessage = nil
                    } catch {
                        lastErrorMessage = error.localizedDescription
                    }
                }
            }
        }

        refreshStreamMetrics()
    }

    private func reattachAllTapsPreservingBuffers() {
        for (_, engine) in tapEngines {
            do {
                try engine.restart(with: engine.target)
                engine.setPaused(isPaused)
            } catch {
                lastErrorMessage = error.localizedDescription
            }
        }
    }

    private func resizeAllBuffers(seconds: Int) {
        for (_, engine) in tapEngines {
            engine.resizeBuffer(durationSeconds: seconds)
        }
        micEngine?.resizeBuffer(durationSeconds: seconds)
        refreshStreamMetrics()
    }

    private func reconcileMicEngine() {
        if settings.micEnabled {
            if micEngine == nil {
                let mic = MicCaptureEngine(bufferDurationSeconds: settings.bufferDuration.seconds)
                mic.setPaused(isPaused)
                mic.start()
                micEngine = mic
            }
        } else {
            micEngine?.wipeBuffer()
            micEngine?.stop()
            micEngine = nil
        }
        refreshStreamMetrics()
    }

    private func refreshStreamMetrics() {
        var streams: [AudioStreamInfo] = []
        var totalBytes = 0
        var anyPermissionWarning = false

        for (streamID, engine) in tapEngines {
            let ring = engine.ringBuffer
            totalBytes += ring.ramBytes
            let warn = engine.hasSilentZeroPermissionWarning
            if warn { anyPermissionWarning = true }

            switch streamID {
            case .globalSystem:
                streams.append(
                    AudioStreamInfo(
                        id: .globalSystem,
                        name: "System Audio",
                        bundleID: nil,
                        pid: nil,
                        iconPNGData: nil,
                        isRunningOutput: engine.isRunningOutputObserved,
                        isMutedOrIgnored: false,
                        rmsLevel: ring.currentRMS,
                        isSpeechActive: ring.isSpeechActive,
                        filledSeconds: ring.filledDuration,
                        maxSeconds: ring.capacityDuration,
                        ramBytes: ring.ramBytes,
                        silentZeroWarning: warn,
                        lastActiveDate: ring.lastActiveDate
                    )
                )
            case .app(let bundleID, _):
                let meta = engineMetadata[streamID]
                streams.append(
                    AudioStreamInfo(
                        id: streamID,
                        name: meta?.name ?? bundleID,
                        bundleID: bundleID,
                        pid: meta?.primaryPID,
                        iconPNGData: meta?.iconPNGData,
                        isRunningOutput: meta?.isRunningOutput ?? false,
                        isMutedOrIgnored: settings.ignoredBundleIDs.contains(bundleID),
                        rmsLevel: ring.currentRMS,
                        isSpeechActive: ring.isSpeechActive,
                        filledSeconds: ring.filledDuration,
                        maxSeconds: ring.capacityDuration,
                        ramBytes: ring.ramBytes,
                        silentZeroWarning: warn,
                        lastActiveDate: ring.lastActiveDate
                    )
                )
            case .microphone:
                break
            }
        }

        if let mic = micEngine {
            let ring = mic.ringBuffer
            totalBytes += ring.ramBytes
            streams.append(
                AudioStreamInfo(
                    id: .microphone,
                    name: "You (Mic)",
                    bundleID: nil,
                    pid: nil,
                    iconPNGData: nil,
                    isRunningOutput: true,
                    isMutedOrIgnored: false,
                    rmsLevel: ring.currentRMS,
                    isSpeechActive: ring.isSpeechActive,
                    filledSeconds: ring.filledDuration,
                    maxSeconds: ring.capacityDuration,
                    ramBytes: ring.ramBytes,
                    silentZeroWarning: false,
                    lastActiveDate: ring.lastActiveDate
                )
            )
        }

        streams.sort { lhs, rhs in
            if lhs.id == .microphone { return false }
            if rhs.id == .microphone { return true }
            if lhs.isRunningOutput != rhs.isRunningOutput {
                return lhs.isRunningOutput && !rhs.isRunningOutput
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        self.activeStreams = streams
        self.totalRAMBytes = totalBytes
        self.hasPermissionWarning = anyPermissionWarning
    }
}
