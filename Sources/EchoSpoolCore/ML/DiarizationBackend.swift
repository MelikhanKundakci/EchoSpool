import Foundation

public protocol DiarizationBackend: Sendable {
    func diarize(samples: [Float]) async throws -> [SpeakerTurn]
}
