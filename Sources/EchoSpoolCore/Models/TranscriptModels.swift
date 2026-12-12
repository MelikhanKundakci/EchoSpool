import Foundation

public struct TranscriptSegment: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public let startTime: TimeInterval
    public let endTime: TimeInterval
    public let relativeOffsetFromEnd: TimeInterval
    public let speakerLabel: String?
    public let text: String
    public let isLocalUser: Bool

    public init(
        id: UUID = UUID(),
        startTime: TimeInterval,
        endTime: TimeInterval,
        relativeOffsetFromEnd: TimeInterval,
        speakerLabel: String? = nil,
        text: String,
        isLocalUser: Bool = false
    ) {
        self.id = id
        self.startTime = startTime
        self.endTime = endTime
        self.relativeOffsetFromEnd = relativeOffsetFromEnd
        self.speakerLabel = speakerLabel
        self.text = text
        self.isLocalUser = isLocalUser
    }

    public var formattedRelativeTimestamp: String {
        let absSeconds = max(0, Int(abs(relativeOffsetFromEnd).rounded()))
        let mins = absSeconds / 60
        let secs = absSeconds % 60
        return String(format: "-%02d:%02d", mins, secs)
    }
}

public struct SpeakerTurn: Hashable, Codable, Sendable {
    public let startTime: TimeInterval
    public let endTime: TimeInterval
    public let speakerID: Int

    public init(startTime: TimeInterval, endTime: TimeInterval, speakerID: Int) {
        self.startTime = startTime
        self.endTime = endTime
        self.speakerID = speakerID
    }
}

public struct RewindResult: Identifiable, Sendable {
    public let id: UUID
    public let streamID: AudioStreamID
    public let streamName: String
    public let lookbackSeconds: TimeInterval
    public let capturedAt: Date
    public let audioSamples: [Float]
    public let sampleRate: Double
    public let detectedLanguage: String?
    public let segments: [TranscriptSegment]
    public let noSpeechDetected: Bool
    public let recapText: String?
    public let diarizationWarning: String?

    public init(
        id: UUID = UUID(),
        streamID: AudioStreamID,
        streamName: String,
        lookbackSeconds: TimeInterval,
        capturedAt: Date = Date(),
        audioSamples: [Float],
        sampleRate: Double = 16_000,
        detectedLanguage: String? = nil,
        segments: [TranscriptSegment],
        noSpeechDetected: Bool = false,
        recapText: String? = nil,
        diarizationWarning: String? = nil
    ) {
        self.id = id
        self.streamID = streamID
        self.streamName = streamName
        self.lookbackSeconds = lookbackSeconds
        self.capturedAt = capturedAt
        self.audioSamples = audioSamples
        self.sampleRate = sampleRate
        self.detectedLanguage = detectedLanguage
        self.segments = segments
        self.noSpeechDetected = noSpeechDetected
        self.recapText = recapText
        self.diarizationWarning = diarizationWarning
    }

    public var plainText: String {
        segments.map { seg in
            if let speaker = seg.speakerLabel {
                return "\(speaker): \(seg.text)"
            }
            return seg.text
        }.joined(separator: "\n")
    }

    public var markdownText: String {
        let header = "### EchoSpool Rewind — \(streamName) (last \(Int(lookbackSeconds))s)\n"
        let body = segments.map { seg in
            let speakerPart = seg.speakerLabel.map { "**\($0)** " } ?? ""
            return "- `\(seg.formattedRelativeTimestamp)` \(speakerPart)\(seg.text)"
        }.joined(separator: "\n")
        return header + "\n" + body
    }

    public func updatingRecap(_ recap: String?) -> RewindResult {
        RewindResult(
            id: id,
            streamID: streamID,
            streamName: streamName,
            lookbackSeconds: lookbackSeconds,
            capturedAt: capturedAt,
            audioSamples: audioSamples,
            sampleRate: sampleRate,
            detectedLanguage: detectedLanguage,
            segments: segments,
            noSpeechDetected: noSpeechDetected,
            recapText: recap,
            diarizationWarning: diarizationWarning
        )
    }
}
