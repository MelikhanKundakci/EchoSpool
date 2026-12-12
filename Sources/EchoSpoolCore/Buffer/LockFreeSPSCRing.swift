import CEchoSpoolRT
import Foundation

/// Swift wrapper around the C11 lock-free SPSC ring buffer.
public final class LockFreeSPSCRing: @unchecked Sendable {
    public let rawPointer: OpaquePointer

    public init(minCapacitySamples: UInt32 = 65_536) {
        guard let ptr = es_spsc_create(minCapacitySamples) else {
            fatalError("Failed to allocate LockFreeSPSCRing")
        }
        self.rawPointer = ptr
    }

    deinit {
        es_spsc_destroy(rawPointer)
    }

    public var capacity: Int {
        Int(es_spsc_capacity(rawPointer))
    }

    public var availableRead: Int {
        Int(es_spsc_available_read(rawPointer))
    }

    public var droppedSamples: UInt64 {
        es_spsc_dropped_samples(rawPointer)
    }

    @discardableResult
    public func write(_ samples: [Float]) -> Int {
        samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return 0 }
            return Int(es_spsc_write(rawPointer, base, UInt32(buf.count)))
        }
    }

    @discardableResult
    public func write(_ buffer: UnsafeBufferPointer<Float>) -> Int {
        guard let base = buffer.baseAddress, !buffer.isEmpty else { return 0 }
        return Int(es_spsc_write(rawPointer, base, UInt32(buffer.count)))
    }

    public func read(into destination: inout [Float], maxCount: Int) -> Int {
        guard maxCount > 0 else { return 0 }
        if destination.count < maxCount {
            destination = [Float](repeating: 0, count: maxCount)
        }
        return destination.withUnsafeMutableBufferPointer { buf in
            guard let base = buf.baseAddress else { return 0 }
            return Int(es_spsc_read(rawPointer, base, UInt32(maxCount)))
        }
    }

    public func resetAndWipe() {
        es_spsc_reset_and_wipe(rawPointer)
    }
}
