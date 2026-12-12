import XCTest
@testable import EchoSpoolCore

final class WAVExporterTests: XCTestCase {
    func testEncodePCM16HeaderAndSamples() throws {
        let samples: [Float] = [0.0, 0.5, -0.5, 1.0, -1.0]
        let wav = WAVExporter.encode(samples: samples, sampleRate: 16_000, format: .pcm16Bit)

        XCTAssertEqual(wav.count, 44 + samples.count * 2)
        XCTAssertEqual(String(data: wav.subdata(in: 0..<4), encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: wav.subdata(in: 8..<12), encoding: .ascii), "WAVE")
        XCTAssertEqual(String(data: wav.subdata(in: 12..<16), encoding: .ascii), "fmt ")
        XCTAssertEqual(String(data: wav.subdata(in: 36..<40), encoding: .ascii), "data")

        let dataSize = wav.subdata(in: 40..<44).withUnsafeBytes { $0.load(as: UInt32.self).littleEndian }
        XCTAssertEqual(dataSize, UInt32(samples.count * 2))

        // Export to temporary URL and verify exact bytes written
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("echospool_test_\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try WAVExporter.export(samples: samples, to: tmp)
        let readBack = try Data(contentsOf: tmp)
        XCTAssertEqual(readBack, wav)
    }
}
