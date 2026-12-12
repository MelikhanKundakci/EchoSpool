import Foundation

public enum WAVEncodingFormat: Sendable {
    case pcm16Bit
    case float32Bit
}

/// Encodes 16 kHz Mono Float32 PCM samples into standard RIFF WAVE data.
/// Disk writes happen ONLY when the user explicitly exports an audio clip.
public enum WAVExporter {
    public static func encode(
        samples: [Float],
        sampleRate: UInt32 = 16_000,
        format: WAVEncodingFormat = .pcm16Bit
    ) -> Data {
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = (format == .pcm16Bit) ? 16 : 32
        let audioFormat: UInt16 = (format == .pcm16Bit) ? 1 : 3 // 1 = PCM, 3 = IEEE Float
        let bytesPerSample = UInt32(bitsPerSample / 8)
        let dataByteCount = UInt32(samples.count) * bytesPerSample
        let riffChunkSize = 36 + dataByteCount
        let byteRate = sampleRate * UInt32(channels) * bytesPerSample
        let blockAlign = channels * UInt16(bytesPerSample)

        var data = Data(capacity: Int(44 + dataByteCount))
        data.append(contentsOf: "RIFF".utf8)
        appendLE(riffChunkSize, to: &data)
        data.append(contentsOf: "WAVE".utf8)

        // fmt subchunk
        data.append(contentsOf: "fmt ".utf8)
        appendLE(UInt32(16), to: &data)
        appendLE(audioFormat, to: &data)
        appendLE(channels, to: &data)
        appendLE(sampleRate, to: &data)
        appendLE(byteRate, to: &data)
        appendLE(blockAlign, to: &data)
        appendLE(bitsPerSample, to: &data)

        // data subchunk
        data.append(contentsOf: "data".utf8)
        appendLE(dataByteCount, to: &data)

        switch format {
        case .pcm16Bit:
            for sample in samples {
                let clamped = max(-1.0, min(1.0, sample))
                let intSample = Int16((clamped * Float(Int16.max)).rounded())
                appendLE(intSample, to: &data)
            }
        case .float32Bit:
            for sample in samples {
                appendLE(sample.bitPattern, to: &data)
            }
        }

        return data
    }

    public static func export(
        samples: [Float],
        to url: URL,
        sampleRate: UInt32 = 16_000,
        format: WAVEncodingFormat = .pcm16Bit
    ) throws {
        let wavData = encode(samples: samples, sampleRate: sampleRate, format: format)
        try wavData.write(to: url, options: .atomic)
    }

    private static func appendLE<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { bytes in
            data.append(contentsOf: bytes)
        }
    }
}
