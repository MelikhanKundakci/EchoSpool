import XCTest
@testable import EchoSpoolCore

final class AudioResamplerTests: XCTestCase {
    func testPassthroughAt16kHz() {
        let resampler = AudioResampler(sourceSampleRate: 16_000, targetSampleRate: 16_000)
        let input: [Float] = [0.1, -0.2, 0.3, -0.4]
        XCTAssertEqual(resampler.resample(input), input)
    }

    func testDownsample48kHzTo16kHzPreservesDurationAndFrequency() {
        let resampler = AudioResampler(sourceSampleRate: 48_000, targetSampleRate: 16_000)
        let freq: Double = 440.0
        let duration: Double = 1.0
        let count = Int(48_000 * duration)
        let input = (0..<count).map { i in
            Float(sin(2.0 * .pi * freq * Double(i) / 48_000.0) * 0.6)
        }

        let output = resampler.resample(input)
        // Expect ~16,000 samples (allow slight converter prime/tail tolerance)
        XCTAssertGreaterThan(output.count, 15_800)
        XCTAssertLessThan(output.count, 16_200)

        // Verify zero-crossings match ~440 Hz (880 crossings per second)
        var crossings = 0
        for i in 1..<output.count {
            if (output[i - 1] < 0 && output[i] >= 0) || (output[i - 1] >= 0 && output[i] < 0) {
                crossings += 1
            }
        }
        let estimatedFreq = Double(crossings) / 2.0 / (Double(output.count) / 16_000.0)
        XCTAssertEqual(estimatedFreq, 440.0, accuracy: 12.0)
    }

    func testDownsample44100HzTo16kHz() {
        let resampler = AudioResampler(sourceSampleRate: 44_100, targetSampleRate: 16_000)
        let input = (0..<44_100).map { i in
            Float(sin(2.0 * .pi * 300.0 * Double(i) / 44_100.0) * 0.5)
        }
        let output = resampler.resample(input)
        XCTAssertGreaterThan(output.count, 15_800)
        XCTAssertLessThan(output.count, 16_200)
    }
}
