import Accelerate
import Foundation

public struct VADTrimResult: Sendable, Equatable {
    public let trimmedSamples: [Float]
    public let leadingTrimSeconds: TimeInterval
    public let trailingTrimSeconds: TimeInterval
    public let hasSpeech: Bool

    public init(
        trimmedSamples: [Float],
        leadingTrimSeconds: TimeInterval,
        trailingTrimSeconds: TimeInterval,
        hasSpeech: Bool
    ) {
        self.trimmedSamples = trimmedSamples
        self.leadingTrimSeconds = leadingTrimSeconds
        self.trailingTrimSeconds = trailingTrimSeconds
        self.hasSpeech = hasSpeech
    }
}

/// Lightweight energy/RMS + peak voice-activity trimmer for 16 kHz Mono Float32 audio.
/// Skips leading/trailing silence and short-circuits completely silent slices before invoking ML.
public struct VADTrimmer: Sendable {
    public let sampleRate: Double
    public let frameDurationMs: Int
    public let rmsThreshold: Float
    public let paddingSeconds: TimeInterval

    public init(
        sampleRate: Double = 16_000,
        frameDurationMs: Int = 20,
        rmsThreshold: Float = 0.008,
        paddingSeconds: TimeInterval = 0.30
    ) {
        self.sampleRate = sampleRate
        self.frameDurationMs = frameDurationMs
        self.rmsThreshold = rmsThreshold
        self.paddingSeconds = paddingSeconds
    }

    public func trim(_ samples: [Float]) -> VADTrimResult {
        guard !samples.isEmpty else {
            return VADTrimResult(trimmedSamples: [], leadingTrimSeconds: 0, trailingTrimSeconds: 0, hasSpeech: false)
        }

        let frameSamples = max(1, Int((sampleRate * Double(frameDurationMs) / 1000.0).rounded()))
        let frameCount = (samples.count + frameSamples - 1) / frameSamples

        var firstSpeechFrame: Int?
        var lastSpeechFrame: Int?

        samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for f in 0..<frameCount {
                let start = f * frameSamples
                let len = min(frameSamples, samples.count - start)
                var rms: Float = 0
                vDSP_rmsqv(base.advanced(by: start), 1, &rms, vDSP_Length(len))
                if rms >= rmsThreshold {
                    if firstSpeechFrame == nil {
                        firstSpeechFrame = f
                    }
                    lastSpeechFrame = f
                }
            }
        }

        guard let firstFrame = firstSpeechFrame, let lastFrame = lastSpeechFrame else {
            return VADTrimResult(
                trimmedSamples: [],
                leadingTrimSeconds: TimeInterval(samples.count) / sampleRate,
                trailingTrimSeconds: 0,
                hasSpeech: false
            )
        }

        let padSamples = Int((paddingSeconds * sampleRate).rounded())
        let startSample = max(0, firstFrame * frameSamples - padSamples)
        let endSample = min(samples.count, (lastFrame + 1) * frameSamples + padSamples)

        let trimmed = Array(samples[startSample..<endSample])
        let leadingTrim = TimeInterval(startSample) / sampleRate
        let trailingTrim = TimeInterval(samples.count - endSample) / sampleRate

        return VADTrimResult(
            trimmedSamples: trimmed,
            leadingTrimSeconds: leadingTrim,
            trailingTrimSeconds: trailingTrim,
            hasSpeech: !trimmed.isEmpty
        )
    }
}
