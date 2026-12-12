import Foundation

public struct RewindPipeline: Sendable {
    public let transcriptionBackend: any TranscriptionBackend
    public let diarizationBackend: (any DiarizationBackend)?
    public let vadTrimmer: VADTrimmer

    public init(
        transcriptionBackend: any TranscriptionBackend,
        diarizationBackend: (any DiarizationBackend)? = nil,
        vadTrimmer: VADTrimmer = VADTrimmer()
    ) {
        self.transcriptionBackend = transcriptionBackend
        self.diarizationBackend = diarizationBackend
        self.vadTrimmer = vadTrimmer
    }

    public func process(
        streamID: AudioStreamID,
        streamName: String,
        lookbackSeconds: TimeInterval,
        targetSamples: [Float],
        micSamples: [Float]? = nil,
        language: String? = nil,
        diarizationEnabled: Bool = false,
        rollingCacheSlice: RollingTranscriptSlice? = nil
    ) async throws -> RewindResult {
        let sampleRate = AudioRingBuffer.sampleRate
        let actualDuration = max(
            TimeInterval(targetSamples.count) / sampleRate,
            TimeInterval(micSamples?.count ?? 0) / sampleRate
        )

        let targetTrim = vadTrimmer.trim(targetSamples)
        let micTrim = (micSamples != nil && streamID != .microphone) ? vadTrimmer.trim(micSamples!) : nil

        let targetHasSpeech = targetTrim.hasSpeech
        let micHasSpeech = micTrim?.hasSpeech ?? false

        // Short-circuit immediately when zero speech is present — never invoke WhisperKit / SpeakerKit.
        if !targetHasSpeech && !micHasSpeech {
            return RewindResult(
                streamID: streamID,
                streamName: streamName,
                lookbackSeconds: lookbackSeconds,
                audioSamples: targetSamples,
                sampleRate: sampleRate,
                detectedLanguage: nil,
                segments: [],
                noSpeechDetected: true
            )
        }

        var remoteSegments: [RawTranscriptSegment] = []
        var speakerTurns: [SpeakerTurn] = []
        var detectedLanguage: String?
        var diarizationWarning: String?

        // Fast-path when diarization is OFF and the rolling background cache already transcribed the prefix
        if targetHasSpeech,
           !diarizationEnabled,
           let cacheSlice = rollingCacheSlice,
           !cacheSlice.cachedSegments.isEmpty,
           cacheSlice.uncoveredTailSeconds <= 20.0
        {
            detectedLanguage = cacheSlice.detectedLanguage
            remoteSegments = cacheSlice.cachedSegments

            let tailStartOffset = max(0, actualDuration - cacheSlice.uncoveredTailSeconds)
            let tailSampleStart = min(targetSamples.count, max(0, Int((tailStartOffset * sampleRate).rounded())))
            let tailSlice = Array(targetSamples[tailSampleStart...])
            let tailTrim = vadTrimmer.trim(tailSlice)

            if tailTrim.hasSpeech {
                let tailOutput = try await transcriptionBackend.transcribe(
                    samples: tailTrim.trimmedSamples,
                    language: language,
                    needWordTimestamps: false
                )
                if detectedLanguage == nil {
                    detectedLanguage = tailOutput.detectedLanguage
                }
                let shift = tailStartOffset + tailTrim.leadingTrimSeconds
                for seg in tailOutput.segments {
                    remoteSegments.append(
                        RawTranscriptSegment(
                            start: seg.start + shift,
                            end: seg.end + shift,
                            text: seg.text
                        )
                    )
                }
            }
        } else if targetHasSpeech {
            let trimmed = targetTrim.trimmedSamples
            let offset = targetTrim.leadingTrimSeconds

            async let transcriptTask = transcriptionBackend.transcribe(
                samples: trimmed,
                language: language,
                needWordTimestamps: diarizationEnabled
            )

            var rawTurns: [SpeakerTurn] = []
            if diarizationEnabled, let diarizer = diarizationBackend, streamID != .microphone {
                do {
                    rawTurns = try await diarizer.diarize(samples: trimmed)
                    if rawTurns.isEmpty {
                        diarizationWarning = "SpeakerKit could not distinguish multiple voices in this clip."
                    }
                } catch {
                    diarizationWarning = "Speaker diarization unavailable: \(error.localizedDescription)"
                }
            }

            let output = try await transcriptTask
            detectedLanguage = output.detectedLanguage
            remoteSegments = output.segments.map { seg in
                RawTranscriptSegment(
                    start: seg.start + offset,
                    end: seg.end + offset,
                    text: seg.text,
                    words: seg.words.map { w in
                        RawWordTiming(word: w.word, start: w.start + offset, end: w.end + offset)
                    }
                )
            }
            speakerTurns = rawTurns.map { turn in
                SpeakerTurn(
                    startTime: turn.startTime + offset,
                    endTime: turn.endTime + offset,
                    speakerID: turn.speakerID
                )
            }
        }

        var micSegments: [RawTranscriptSegment] = []
        if micHasSpeech, let micTrim {
            let micOutput = try await transcriptionBackend.transcribe(
                samples: micTrim.trimmedSamples,
                language: language ?? detectedLanguage,
                needWordTimestamps: false
            )
            if detectedLanguage == nil {
                detectedLanguage = micOutput.detectedLanguage
            }
            let micOffset = micTrim.leadingTrimSeconds
            micSegments = micOutput.segments.map { seg in
                RawTranscriptSegment(
                    start: seg.start + micOffset,
                    end: seg.end + micOffset,
                    text: seg.text
                )
            }
        }

        let mergedSegments: [TranscriptSegment]
        if streamID == .microphone {
            mergedSegments = SpeakerTimelineMerger.merge(
                remoteSegments: [],
                speakerTurns: [],
                micSegments: remoteSegments,
                totalWindowDuration: actualDuration,
                assignFallbackSpeakerWhenDiarizing: false
            )
        } else {
            mergedSegments = SpeakerTimelineMerger.merge(
                remoteSegments: remoteSegments,
                speakerTurns: speakerTurns,
                micSegments: micSegments,
                totalWindowDuration: actualDuration,
                assignFallbackSpeakerWhenDiarizing: diarizationEnabled
            )
        }

        return RewindResult(
            streamID: streamID,
            streamName: streamName,
            lookbackSeconds: lookbackSeconds,
            audioSamples: targetSamples.isEmpty ? (micSamples ?? []) : targetSamples,
            sampleRate: sampleRate,
            detectedLanguage: detectedLanguage,
            segments: mergedSegments,
            noSpeechDetected: mergedSegments.isEmpty,
            diarizationWarning: diarizationWarning
        )
    }
}
