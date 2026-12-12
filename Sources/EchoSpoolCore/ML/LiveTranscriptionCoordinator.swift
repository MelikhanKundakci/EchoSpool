import Combine
import Foundation

/// Periodically transcribes newly arrived 12-second speech chunks in the background
/// into `RollingTranscriptBuffer` so pressing Rewind for 2m–5m returns nearly instantaneously.
@MainActor
public final class LiveTranscriptionCoordinator {
    private let tapCoordinator: TapCoordinator
    private let settings: SettingsStore
    private let modelManager: EchoSpoolModelManager
    private let transcriptionBackend: any TranscriptionBackend
    private let rollingCache: RollingTranscriptBuffer
    private let vadTrimmer: VADTrimmer

    private var timer: Timer?
    private var activeTask: Task<Void, Never>?
    private var isPausedByUserRewind = false

    public init(
        tapCoordinator: TapCoordinator,
        settings: SettingsStore,
        modelManager: EchoSpoolModelManager,
        transcriptionBackend: any TranscriptionBackend,
        rollingCache: RollingTranscriptBuffer,
        vadTrimmer: VADTrimmer = VADTrimmer()
    ) {
        self.tapCoordinator = tapCoordinator
        self.settings = settings
        self.modelManager = modelManager
        self.transcriptionBackend = transcriptionBackend
        self.rollingCache = rollingCache
        self.vadTrimmer = vadTrimmer
    }

    public func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 11.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        activeTask?.cancel()
        activeTask = nil
    }

    public func setSuspendedForUserRewind(_ suspended: Bool) {
        isPausedByUserRewind = suspended
        if suspended {
            activeTask?.cancel()
            activeTask = nil
        }
    }

    private func tick() {
        guard settings.liveBackgroundTranscription,
              !tapCoordinator.isPaused,
              !isPausedByUserRewind,
              !settings.diarizationEnabled,
              activeTask == nil,
              modelManager.installedModels.contains(settings.selectedModelPreset)
        else {
            return
        }

        let now = Date()
        let retention = TimeInterval(settings.bufferDuration.seconds)
        let language = settings.languageOverride

        // Pick active streams with recent audio activity
        let candidates = tapCoordinator.activeStreams.filter { stream in
            stream.filledSeconds >= 2.0 &&
            (stream.isSpeechActive || now.timeIntervalSince(stream.lastActiveDate) <= 15.0)
        }
        guard !candidates.isEmpty else { return }

        var jobs: [(id: AudioStreamID, samples: [Float], chunkStart: Date, chunkEnd: Date)] = []
        for stream in candidates {
            let lastDate = rollingCache.lastTranscribedDate(for: stream.id)
            let delta = lastDate.map { now.timeIntervalSince($0) } ?? min(12.0, stream.filledSeconds)
            let chunkSeconds = min(14.0, max(2.0, delta))
            guard chunkSeconds >= 2.0 else { continue }

            let samples = tapCoordinator.snapshot(streamID: stream.id, lastSeconds: chunkSeconds)
            guard !samples.isEmpty else { continue }
            let actualSeconds = TimeInterval(samples.count) / AudioRingBuffer.sampleRate
            let chunkStart = now.addingTimeInterval(-actualSeconds)
            jobs.append((stream.id, samples, chunkStart, now))
        }

        guard !jobs.isEmpty else { return }

        let backend = self.transcriptionBackend
        let cache = self.rollingCache
        let trimmer = self.vadTrimmer

        activeTask = Task.detached(priority: .utility) { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    self?.activeTask = nil
                }
            }

            for job in jobs {
                if Task.isCancelled { break }
                let trimmed = trimmer.trim(job.samples)
                let trimmedSpeechSeconds = TimeInterval(trimmed.trimmedSamples.count) / AudioRingBuffer.sampleRate
                guard trimmed.hasSpeech else {
                    cache.append(
                        segments: [],
                        for: job.id,
                        chunkStartWallDate: job.chunkStart,
                        chunkEndWallDate: job.chunkEnd,
                        detectedLanguage: nil,
                        retentionSeconds: retention
                    )
                    continue
                }
                // Wait until at least 5s of real speech accumulates so tiny fragments don't misdetect language
                guard trimmedSpeechSeconds >= 5.0 else {
                    continue
                }

                do {
                    let out = try await backend.transcribe(
                        samples: trimmed.trimmedSamples,
                        language: language,
                        needWordTimestamps: false
                    )
                    let shifted = out.segments.map { seg in
                        RawTranscriptSegment(
                            start: seg.start + trimmed.leadingTrimSeconds,
                            end: seg.end + trimmed.leadingTrimSeconds,
                            text: seg.text
                        )
                    }
                    cache.append(
                        segments: shifted,
                        for: job.id,
                        chunkStartWallDate: job.chunkStart,
                        chunkEndWallDate: job.chunkEnd,
                        detectedLanguage: out.detectedLanguage,
                        retentionSeconds: retention
                    )
                } catch {
                    // Best-effort background cache; foreground RewindPipeline remains authoritative
                }
            }
        }
    }
}
