import AVFoundation
import Foundation

/// Stateful mono Float32 resampler targeting 16 kHz Mono Float32 for WhisperKit / SpeakerKit.
public final class AudioResampler: @unchecked Sendable {
    public let targetSampleRate: Double
    private var sourceSampleRate: Double
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?
    private var outputFormat: AVAudioFormat?

    public init(sourceSampleRate: Double = 48_000, targetSampleRate: Double = 16_000) {
        self.sourceSampleRate = sourceSampleRate
        self.targetSampleRate = targetSampleRate
        rebuildConverterIfNeeded(sourceSampleRate: sourceSampleRate)
    }

    public func updateSourceSampleRate(_ newRate: Double) {
        guard newRate > 0, abs(newRate - sourceSampleRate) > 0.5 else { return }
        sourceSampleRate = newRate
        rebuildConverterIfNeeded(sourceSampleRate: newRate)
    }

    private func rebuildConverterIfNeeded(sourceSampleRate: Double) {
        guard sourceSampleRate > 0 else { return }
        guard abs(sourceSampleRate - targetSampleRate) > 0.5 else {
            converter = nil
            inputFormat = nil
            outputFormat = nil
            return
        }
        guard let inFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sourceSampleRate, channels: 1, interleaved: false),
              let outFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: targetSampleRate, channels: 1, interleaved: false),
              let conv = AVAudioConverter(from: inFmt, to: outFmt)
        else {
            converter = nil
            return
        }
        conv.sampleRateConverterQuality = AVAudioQuality.high.rawValue
        self.inputFormat = inFmt
        self.outputFormat = outFmt
        self.converter = conv
    }

    /// Resamples mono Float32 samples from `sourceSampleRate` to `targetSampleRate` (16 kHz).
    public func resample(_ input: [Float]) -> [Float] {
        guard !input.isEmpty else { return [] }
        if abs(sourceSampleRate - targetSampleRate) <= 0.5 {
            return input
        }

        guard let converter, let inputFormat, let outputFormat else {
            return linearResample(input, from: sourceSampleRate, to: targetSampleRate)
        }

        let inFrameCount = AVAudioFrameCount(input.count)
        guard let inBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: inFrameCount) else {
            return linearResample(input, from: sourceSampleRate, to: targetSampleRate)
        }
        inBuffer.frameLength = inFrameCount
        if let channelData = inBuffer.floatChannelData?[0] {
            input.withUnsafeBufferPointer { src in
                if let base = src.baseAddress {
                    channelData.update(from: base, count: input.count)
                }
            }
        }

        let ratio = targetSampleRate / sourceSampleRate
        let expectedOutFrames = max(1, AVAudioFrameCount(ceil(Double(input.count) * ratio)) + 16)
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: expectedOutFrames) else {
            return linearResample(input, from: sourceSampleRate, to: targetSampleRate)
        }

        var consumed = false
        var error: NSError?
        let status = converter.convert(to: outBuffer, error: &error) { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return inBuffer
        }

        if status == .error || error != nil || outBuffer.frameLength == 0 {
            return linearResample(input, from: sourceSampleRate, to: targetSampleRate)
        }

        guard let outChannel = outBuffer.floatChannelData?[0] else { return [] }
        let outCount = Int(outBuffer.frameLength)
        return Array(UnsafeBufferPointer(start: outChannel, count: outCount))
    }

    private func linearResample(_ input: [Float], from srcRate: Double, to dstRate: Double) -> [Float] {
        let ratio = srcRate / dstRate
        let outCount = max(1, Int((Double(input.count) / ratio).rounded()))
        var output = [Float](repeating: 0, count: outCount)
        let lastIndex = input.count - 1
        for i in 0..<outCount {
            let srcPos = Double(i) * ratio
            let idx = Int(srcPos)
            if idx >= lastIndex {
                output[i] = input[lastIndex]
            } else {
                let frac = Float(srcPos - Double(idx))
                output[i] = input[idx] * (1.0 - frac) + input[idx + 1] * frac
            }
        }
        return output
    }
}
