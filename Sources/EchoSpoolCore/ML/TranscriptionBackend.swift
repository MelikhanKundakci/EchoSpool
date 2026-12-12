import Foundation

public struct RawWordTiming: Hashable, Sendable {
    public let word: String
    public let start: TimeInterval
    public let end: TimeInterval

    public init(word: String, start: TimeInterval, end: TimeInterval) {
        self.word = word
        self.start = start
        self.end = end
    }
}

public struct RawTranscriptSegment: Hashable, Sendable {
    public let start: TimeInterval
    public let end: TimeInterval
    public let text: String
    public let words: [RawWordTiming]

    public init(start: TimeInterval, end: TimeInterval, text: String, words: [RawWordTiming] = []) {
        self.start = start
        self.end = end
        self.text = text
        self.words = words
    }
}

public struct RawTranscriptionOutput: Hashable, Sendable {
    public let text: String
    public let detectedLanguage: String?
    public let segments: [RawTranscriptSegment]

    public init(text: String, detectedLanguage: String?, segments: [RawTranscriptSegment]) {
        self.text = text
        self.detectedLanguage = detectedLanguage
        self.segments = segments
    }
}

public protocol TranscriptionBackend: Sendable {
    func transcribe(samples: [Float], language: String?, needWordTimestamps: Bool) async throws -> RawTranscriptionOutput
}

public extension TranscriptionBackend {
    func transcribe(samples: [Float], language: String?) async throws -> RawTranscriptionOutput {
        try await transcribe(samples: samples, language: language, needWordTimestamps: false)
    }
}
