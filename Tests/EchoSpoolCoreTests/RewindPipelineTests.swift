import XCTest
@testable import EchoSpoolCore

private actor MockTranscriptionBackend: TranscriptionBackend {
    private(set) var invocationCount = 0
    private let responder: @Sendable ([Float], String?, Bool) -> RawTranscriptionOutput

    init(responder: @escaping @Sendable ([Float], String?, Bool) -> RawTranscriptionOutput) {
        self.responder = responder
    }

    func transcribe(samples: [Float], language: String?, needWordTimestamps: Bool) async throws -> RawTranscriptionOutput {
        invocationCount += 1
        return responder(samples, language, needWordTimestamps)
    }
}

private actor MockDiarizationBackend: DiarizationBackend {
    private(set) var invocationCount = 0
    private let turns: [SpeakerTurn]

    init(turns: [SpeakerTurn]) {
        self.turns = turns
    }

    func diarize(samples: [Float]) async throws -> [SpeakerTurn] {
        invocationCount += 1
        return turns
    }
}

final class RewindPipelineTests: XCTestCase {
    func testSilentSliceShortCircuitsWithoutInvokingMLBackends() async throws {
        let mockASR = MockTranscriptionBackend { _, _, _ in
            XCTFail("Transcription backend must not be called on silent audio")
            return RawTranscriptionOutput(text: "", detectedLanguage: nil, segments: [])
        }
        let mockDiarizer = MockDiarizationBackend(turns: [])

        let pipeline = RewindPipeline(
            transcriptionBackend: mockASR,
            diarizationBackend: mockDiarizer,
            vadTrimmer: VADTrimmer(sampleRate: 16_000, rmsThreshold: 0.01)
        )

        let silence = [Float](repeating: 0.0002, count: 16_000 * 5)
        let result = try await pipeline.process(
            streamID: .app(bundleID: "com.hnc.Discord", pid: 0),
            streamName: "Discord",
            lookbackSeconds: 5,
            targetSamples: silence,
            micSamples: silence,
            diarizationEnabled: true
        )

        XCTAssertTrue(result.noSpeechDetected)
        XCTAssertTrue(result.segments.isEmpty)
        let asrCalls = await mockASR.invocationCount
        let diarizerCalls = await mockDiarizer.invocationCount
        XCTAssertEqual(asrCalls, 0)
        XCTAssertEqual(diarizerCalls, 0)
    }

    func testWordLevelSpeakerTimelineMergerSplitsSingleSegmentAcrossSpeakers() {
        let segment = RawTranscriptSegment(
            start: 1.0,
            end: 6.0,
            text: "How is the deploy going? Pretty good, tests passed.",
            words: [
                RawWordTiming(word: "How ", start: 1.0, end: 1.4),
                RawWordTiming(word: "is ", start: 1.4, end: 1.7),
                RawWordTiming(word: "the ", start: 1.7, end: 2.0),
                RawWordTiming(word: "deploy ", start: 2.0, end: 2.5),
                RawWordTiming(word: "going? ", start: 2.5, end: 3.1),
                RawWordTiming(word: "Pretty ", start: 3.6, end: 4.1),
                RawWordTiming(word: "good, ", start: 4.1, end: 4.6),
                RawWordTiming(word: "tests ", start: 4.6, end: 5.2),
                RawWordTiming(word: "passed.", start: 5.2, end: 6.0),
            ]
        )

        let turns = [
            SpeakerTurn(startTime: 0.9, endTime: 3.2, speakerID: 10),
            SpeakerTurn(startTime: 3.5, endTime: 6.1, speakerID: 20),
        ]

        let merged = SpeakerTimelineMerger.merge(
            remoteSegments: [segment],
            speakerTurns: turns,
            micSegments: [],
            totalWindowDuration: 10.0,
            assignFallbackSpeakerWhenDiarizing: true
        )

        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged[0].speakerLabel, "Speaker A")
        XCTAssertEqual(merged[0].text, "How is the deploy going?")
        XCTAssertEqual(merged[1].speakerLabel, "Speaker B")
        XCTAssertEqual(merged[1].text, "Pretty good, tests passed.")
    }

    func testSpeakerTimelineMergerNormalizesFirstAppearanceAndMergesYouTrack() {
        let remote = [
            RawTranscriptSegment(start: 2.0, end: 5.0, text: "Hey, can you hear me?"),
            RawTranscriptSegment(start: 8.0, end: 12.0, text: "Yes, loud and clear."),
            RawTranscriptSegment(start: 14.0, end: 18.0, text: "Let's check the release notes."),
        ]
        let turns = [
            SpeakerTurn(startTime: 1.8, endTime: 5.2, speakerID: 42),
            SpeakerTurn(startTime: 7.9, endTime: 12.1, speakerID: 7),
            SpeakerTurn(startTime: 13.8, endTime: 18.2, speakerID: 42),
        ]
        let mic = [
            RawTranscriptSegment(start: 6.0, end: 7.5, text: "Hold on, checking my mic."),
        ]

        let merged = SpeakerTimelineMerger.merge(
            remoteSegments: remote,
            speakerTurns: turns,
            micSegments: mic,
            totalWindowDuration: 60.0,
            assignFallbackSpeakerWhenDiarizing: true
        )

        XCTAssertEqual(merged.count, 4)
        XCTAssertEqual(merged[0].speakerLabel, "Speaker A")
        XCTAssertFalse(merged[0].isLocalUser)
        XCTAssertEqual(merged[0].formattedRelativeTimestamp, "-00:58")

        XCTAssertEqual(merged[1].speakerLabel, "You")
        XCTAssertTrue(merged[1].isLocalUser)
        XCTAssertEqual(merged[1].formattedRelativeTimestamp, "-00:54")

        XCTAssertEqual(merged[2].speakerLabel, "Speaker B")
        XCTAssertEqual(merged[3].speakerLabel, "Speaker A")
        XCTAssertEqual(merged[3].formattedRelativeTimestamp, "-00:46")
    }

    func testPipelineOffsetsTrimmedTimestampsAndCombinesRemoteWithMic() async throws {
        let sampleRate = 16_000
        let oneSecSilence = [Float](repeating: 0, count: sampleRate)
        let twoSecTone = (0..<(sampleRate * 2)).map { Float(sin(Double($0) * 0.1) * 0.25) }
        let remoteBuffer = oneSecSilence + twoSecTone + oneSecSilence

        let micBuffer = [Float](repeating: 0, count: Int(Double(sampleRate) * 2.5))
            + (0..<sampleRate).map { Float(sin(Double($0) * 0.15) * 0.3) }
            + [Float](repeating: 0, count: sampleRate / 2)

        let mockASR = MockTranscriptionBackend { samples, _, _ in
            if samples.count > 30_000 {
                return RawTranscriptionOutput(
                    text: "Remote hello",
                    detectedLanguage: "en",
                    segments: [RawTranscriptSegment(start: 0.2, end: 1.5, text: "Remote hello")]
                )
            } else {
                return RawTranscriptionOutput(
                    text: "Local reply",
                    detectedLanguage: "en",
                    segments: [RawTranscriptSegment(start: 0.1, end: 0.9, text: "Local reply")]
                )
            }
        }

        let pipeline = RewindPipeline(
            transcriptionBackend: mockASR,
            diarizationBackend: nil,
            vadTrimmer: VADTrimmer(sampleRate: 16_000, frameDurationMs: 20, rmsThreshold: 0.01, paddingSeconds: 0.2)
        )

        let result = try await pipeline.process(
            streamID: .app(bundleID: "com.hnc.Discord", pid: 0),
            streamName: "Discord",
            lookbackSeconds: 4,
            targetSamples: remoteBuffer,
            micSamples: micBuffer,
            diarizationEnabled: false
        )

        XCTAssertFalse(result.noSpeechDetected)
        XCTAssertEqual(result.detectedLanguage, "en")
        XCTAssertEqual(result.segments.count, 2)
        XCTAssertEqual(result.segments[0].text, "Remote hello")
        XCTAssertEqual(result.segments[0].speakerLabel, "Remote")
        XCTAssertEqual(result.segments[1].text, "Local reply")
        XCTAssertEqual(result.segments[1].speakerLabel, "You")
        XCTAssertTrue(result.segments[1].isLocalUser)
        XCTAssertLessThan(result.segments[0].startTime, result.segments[1].startTime)
    }

    func testRollingTranscriptBufferSliceAndWipe() {
        let cache = RollingTranscriptBuffer()
        let streamID = AudioStreamID.app(bundleID: "com.microsoft.teams2", pid: 0)
        let now = Date()

        cache.append(
            segments: [RawTranscriptSegment(start: 2, end: 8, text: "We should ship the cask update today.")],
            for: streamID,
            chunkStartWallDate: now.addingTimeInterval(-30),
            chunkEndWallDate: now.addingTimeInterval(-8),
            detectedLanguage: "en",
            retentionSeconds: 120
        )

        let slice = cache.slice(for: streamID, lastSeconds: 60, now: now)
        XCTAssertEqual(slice.cachedSegments.count, 1)
        XCTAssertEqual(slice.cachedSegments[0].text, "We should ship the cask update today.")
        XCTAssertEqual(slice.uncoveredTailSeconds, 8.0, accuracy: 0.1)
        XCTAssertEqual(slice.detectedLanguage, "en")

        cache.wipeAll()
        XCTAssertNil(cache.lastTranscribedDate(for: streamID))
        let afterWipe = cache.slice(for: streamID, lastSeconds: 60, now: now)
        XCTAssertTrue(afterWipe.cachedSegments.isEmpty)
    }

    func testFastLocalCatchUpExtractsTopicAndQuestion() {
        let transcript = """
        Speaker A: We finished migrating the Core Audio process taps for Teams.
        Speaker B: Can you confirm if the zero-fill RAM wipe tests passed?
        """
        let recap = RecapEngine.fastLocalCatchUp(from: transcript)
        XCTAssertTrue(recap.contains("Recent topic:"))
        XCTAssertTrue(recap.contains("Question asked:"))
        XCTAssertTrue(recap.contains("zero-fill RAM wipe tests passed?"))
    }
}
