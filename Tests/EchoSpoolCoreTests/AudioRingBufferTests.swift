import XCTest
@testable import EchoSpoolCore

final class AudioRingBufferTests: XCTestCase {
    func testWrapAroundAndSnapshotClamping() {
        let buffer = AudioRingBuffer(durationSeconds: 2) // 32,000 samples
        XCTAssertEqual(buffer.ramBytes, 32_000 * MemoryLayout<Float>.size)

        // Write 2.5 seconds of ramp data (40,000 samples) -> wraps around
        let total = 40_000
        let samples = (0..<total).map { Float($0) }
        buffer.append(samples)

        XCTAssertEqual(buffer.filledDuration, 2.0, accuracy: 0.0001)

        // Snapshot last 1 second -> samples [24000..<40000]
        let lastOneSec = buffer.snapshot(lastSeconds: 1.0)
        XCTAssertEqual(lastOneSec.count, 16_000)
        XCTAssertEqual(lastOneSec.first, 24_000)
        XCTAssertEqual(lastOneSec.last, 39_999)

        // Requesting more than capacity clamps to 2 seconds [8000..<40000]
        let clamped = buffer.snapshot(lastSeconds: 10.0)
        XCTAssertEqual(clamped.count, 32_000)
        XCTAssertEqual(clamped.first, 8_000)
        XCTAssertEqual(clamped.last, 39_999)
    }

    func testResizePreservesMostRecentSamples() {
        let buffer = AudioRingBuffer(durationSeconds: 3)
        let samples = (0..<48_000).map { Float($0) }
        buffer.append(samples)

        buffer.resize(durationSeconds: 1)
        XCTAssertEqual(buffer.capacityDuration, 1.0, accuracy: 0.0001)
        XCTAssertEqual(buffer.filledDuration, 1.0, accuracy: 0.0001)
        let snap = buffer.snapshot(lastSeconds: 1.0)
        XCTAssertEqual(snap.count, 16_000)
        XCTAssertEqual(snap.first, 32_000)
        XCTAssertEqual(snap.last, 47_999)
    }

    func testWipeZeroFillsEverySampleInRAM() {
        let buffer = AudioRingBuffer(durationSeconds: 1)
        let tone = (0..<16_000).map { sinf(Float($0) * 0.05) * 0.5 }
        buffer.append(tone)
        XCTAssertGreaterThan(buffer.currentRMS, 0.1)
        XCTAssertTrue(buffer.isSpeechActive)

        buffer.wipe()
        XCTAssertEqual(buffer.filledDuration, 0)
        XCTAssertEqual(buffer.currentRMS, 0)
        XCTAssertFalse(buffer.isSpeechActive)
        XCTAssertTrue(buffer.snapshot(lastSeconds: 1.0).isEmpty)

        let raw = buffer._debugInspectBackingStorage()
        XCTAssertTrue(raw.allSatisfy { $0 == 0.0 })
    }
}
