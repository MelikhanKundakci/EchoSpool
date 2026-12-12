import XCTest
@testable import EchoSpoolCore

final class VADTrimmerTests: XCTestCase {
    func testPureSilenceShortCircuitsImmediately() {
        let trimmer = VADTrimmer(sampleRate: 16_000, rmsThreshold: 0.008)
        let silence = [Float](repeating: 0.0001, count: 16_000 * 5)
        let result = trimmer.trim(silence)

        XCTAssertFalse(result.hasSpeech)
        XCTAssertTrue(result.trimmedSamples.isEmpty)
    }

    func testLeadingAndTrailingSilenceTrimmedWithPadding() {
        let trimmer = VADTrimmer(sampleRate: 16_000, frameDurationMs: 20, rmsThreshold: 0.01, paddingSeconds: 0.2)
        let leadingSilence = [Float](repeating: 0.0, count: 16_000 * 2) // 2s silence
        let speech = (0..<16_000).map { i in Float(sin(Double(i) * 0.1) * 0.25) } // 1s speech
        let trailingSilence = [Float](repeating: 0.0, count: 16_000 * 2) // 2s silence

        let combined = leadingSilence + speech + trailingSilence
        let result = trimmer.trim(combined)

        XCTAssertTrue(result.hasSpeech)
        // 2s leading trimmed minus 0.2s padding -> ~1.8s
        XCTAssertEqual(result.leadingTrimSeconds, 1.8, accuracy: 0.05)
        XCTAssertEqual(result.trailingTrimSeconds, 1.8, accuracy: 0.05)
        // Expected length: ~1.0s speech + 0.4s padding = ~22,400 samples
        XCTAssertEqual(Double(result.trimmedSamples.count) / 16_000.0, 1.4, accuracy: 0.08)
    }
}
