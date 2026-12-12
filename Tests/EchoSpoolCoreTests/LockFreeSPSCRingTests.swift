import XCTest
@testable import EchoSpoolCore

final class LockFreeSPSCRingTests: XCTestCase {
    func testPowerOfTwoCapacityRoundingAndFIFOWrapAround() {
        let ring = LockFreeSPSCRing(minCapacitySamples: 6)
        XCTAssertEqual(ring.capacity, 8)

        let firstBatch: [Float] = [1, 2, 3, 4, 5]
        XCTAssertEqual(ring.write(firstBatch), 5)
        XCTAssertEqual(ring.availableRead, 5)

        var out = [Float](repeating: 0, count: 3)
        XCTAssertEqual(ring.read(into: &out, maxCount: 3), 3)
        XCTAssertEqual(Array(out.prefix(3)), [1, 2, 3])

        // Write 6 more to wrap across capacity boundary (2 remain + 6 = 8)
        let secondBatch: [Float] = [6, 7, 8, 9, 10, 11]
        XCTAssertEqual(ring.write(secondBatch), 6)
        XCTAssertEqual(ring.availableRead, 8)

        // Overflow write should drop and count dropped samples
        XCTAssertEqual(ring.write([12, 13]), 0)
        XCTAssertEqual(ring.droppedSamples, 2)

        var allOut = [Float](repeating: 0, count: 8)
        XCTAssertEqual(ring.read(into: &allOut, maxCount: 8), 8)
        XCTAssertEqual(allOut, [4, 5, 6, 7, 8, 9, 10, 11])
        XCTAssertEqual(ring.availableRead, 0)
    }

    func testConcurrentProducerConsumerOrder() {
        let ring = LockFreeSPSCRing(minCapacitySamples: 4096)
        let totalCount = 50_000
        let producerDone = expectation(description: "producer")
        let consumerDone = expectation(description: "consumer")

        DispatchQueue.global(qos: .userInitiated).async {
            var idx = 0
            while idx < totalCount {
                let batchSize = min(128, totalCount - idx)
                let freeSpace = ring.capacity - ring.availableRead
                if freeSpace < batchSize {
                    Thread.sleep(forTimeInterval: 0.0001)
                    continue
                }
                let chunk = (0..<batchSize).map { Float(idx + $0) }
                let written = ring.write(chunk)
                idx += written
            }
            producerDone.fulfill()
        }

        var received = [Float]()
        received.reserveCapacity(totalCount)
        DispatchQueue.global(qos: .userInitiated).async {
            var scratch = [Float](repeating: 0, count: 256)
            while received.count < totalCount {
                let n = ring.read(into: &scratch, maxCount: 256)
                if n > 0 {
                    received.append(contentsOf: scratch[0..<n])
                } else {
                    Thread.sleep(forTimeInterval: 0.0001)
                }
            }
            consumerDone.fulfill()
        }

        wait(for: [producerDone, consumerDone], timeout: 5.0)
        XCTAssertEqual(received.count, totalCount)
        XCTAssertEqual(ring.droppedSamples, 0)
        for i in 0..<totalCount {
            if received[i] != Float(i) {
                XCTFail("Mismatch at index \(i): got \(received[i])")
                break
            }
        }

        ring.resetAndWipe()
        XCTAssertEqual(ring.availableRead, 0)
        XCTAssertEqual(ring.droppedSamples, 0)
    }
}
