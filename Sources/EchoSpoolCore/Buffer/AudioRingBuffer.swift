import Accelerate
import Foundation
import os

/// Fixed-capacity RAM-only 16 kHz Mono Float32 circular audio buffer.
/// All mutations and non-destructive snapshots are protected by `os_unfair_lock`
/// on background/consumer queues (never called inside Core Audio's real-time IOProc).
public final class AudioRingBuffer: @unchecked Sendable {
    public static let sampleRate: Double = 16_000.0

    private let lock = OSAllocatedUnfairLock(initialState: State(durationSeconds: 60))

    private struct State {
        var storage: [Float]
        var capacitySamples: Int
        var writeHead: Int = 0
        var totalWritten: Int = 0
        var lastRMS: Float = 0
        var lastSpeechActive: Bool = false
        var lastActiveDate: Date = .distantPast

        init(durationSeconds: Int) {
            let clamped = max(1, durationSeconds)
            let cap = clamped * Int(AudioRingBuffer.sampleRate)
            self.capacitySamples = cap
            self.storage = [Float](repeating: 0, count: cap)
        }
    }

    public init(durationSeconds: Int = 60) {
        _ = lock.withLock { state in
            state = State(durationSeconds: durationSeconds)
        }
    }

    deinit {
        wipe()
    }

    public var capacityDuration: TimeInterval {
        lock.withLock { state in
            TimeInterval(state.capacitySamples) / Self.sampleRate
        }
    }

    public var filledDuration: TimeInterval {
        lock.withLock { state in
            let filled = min(state.totalWritten, state.capacitySamples)
            return TimeInterval(filled) / Self.sampleRate
        }
    }

    public var ramBytes: Int {
        lock.withLock { state in
            state.capacitySamples * MemoryLayout<Float>.size
        }
    }

    public var currentRMS: Float {
        lock.withLock { $0.lastRMS }
    }

    public var isSpeechActive: Bool {
        lock.withLock { $0.lastSpeechActive }
    }

    public var lastActiveDate: Date {
        lock.withLock { $0.lastActiveDate }
    }

    public func append(_ samples: [Float]) {
        samples.withUnsafeBufferPointer { buf in
            append(buf)
        }
    }

    public func append(_ samples: UnsafeBufferPointer<Float>) {
        guard let base = samples.baseAddress, !samples.isEmpty else { return }

        var rms: Float = 0
        vDSP_rmsqv(base, 1, &rms, vDSP_Length(samples.count))
        let speechActive = rms >= 0.008

        lock.withLock { state in
            let cap = state.capacitySamples
            guard cap > 0 else { return }

            let count = samples.count
            if count >= cap {
                let tailStart = count - cap
                state.storage.withUnsafeMutableBufferPointer { dst in
                    guard let dstBase = dst.baseAddress else { return }
                    dstBase.update(from: base.advanced(by: tailStart), count: cap)
                }
                state.writeHead = 0
                state.totalWritten += count
            } else {
                let firstPart = min(count, cap - state.writeHead)
                let secondPart = count - firstPart
                state.storage.withUnsafeMutableBufferPointer { dst in
                    guard let dstBase = dst.baseAddress else { return }
                    dstBase.advanced(by: state.writeHead).update(from: base, count: firstPart)
                    if secondPart > 0 {
                        dstBase.update(from: base.advanced(by: firstPart), count: secondPart)
                    }
                }
                state.writeHead = (state.writeHead + count) % cap
                state.totalWritten += count
            }

            state.lastRMS = rms
            state.lastSpeechActive = speechActive
            if rms >= 0.002 {
                state.lastActiveDate = Date()
            }
        }
    }

    /// Non-destructive chronological snapshot of the last `lastSeconds` of audio.
    public func snapshot(lastSeconds: TimeInterval) -> [Float] {
        guard lastSeconds > 0 else { return [] }
        let requestedSamples = Int((lastSeconds * Self.sampleRate).rounded())

        return lock.withLock { state in
            let available = min(state.totalWritten, state.capacitySamples)
            let count = min(requestedSamples, available)
            guard count > 0 else { return [] }

            var result = [Float](repeating: 0, count: count)
            let cap = state.capacitySamples
            let startIdx = (state.writeHead - count + cap) % cap
            let firstPart = min(count, cap - startIdx)
            let secondPart = count - firstPart

            state.storage.withUnsafeBufferPointer { src in
                guard let srcBase = src.baseAddress else { return }
                result.withUnsafeMutableBufferPointer { dst in
                    guard let dstBase = dst.baseAddress else { return }
                    dstBase.update(from: srcBase.advanced(by: startIdx), count: firstPart)
                    if secondPart > 0 {
                        dstBase.advanced(by: firstPart).update(from: srcBase, count: secondPart)
                    }
                }
            }
            return result
        }
    }

    /// Resizes the ring buffer while preserving the most recent samples that fit.
    public func resize(durationSeconds: Int) {
        let clamped = max(1, durationSeconds)
        let newCap = clamped * Int(Self.sampleRate)

        lock.withLock { state in
            guard newCap != state.capacitySamples else { return }

            let available = min(state.totalWritten, state.capacitySamples)
            let keepCount = min(available, newCap)
            var newStorage = [Float](repeating: 0, count: newCap)

            if keepCount > 0 {
                let oldCap = state.capacitySamples
                let startIdx = (state.writeHead - keepCount + oldCap) % oldCap
                let firstPart = min(keepCount, oldCap - startIdx)
                let secondPart = keepCount - firstPart

                state.storage.withUnsafeBufferPointer { src in
                    guard let srcBase = src.baseAddress else { return }
                    newStorage.withUnsafeMutableBufferPointer { dst in
                        guard let dstBase = dst.baseAddress else { return }
                        dstBase.update(from: srcBase.advanced(by: startIdx), count: firstPart)
                        if secondPart > 0 {
                            dstBase.advanced(by: firstPart).update(from: srcBase, count: secondPart)
                        }
                    }
                }
            }

            // Explicitly zero-fill old storage before dropping it
            Self.zeroFill(&state.storage)
            state.storage = newStorage
            state.capacitySamples = newCap
            state.writeHead = keepCount % newCap
            state.totalWritten = keepCount
        }
    }

    /// Explicitly zero-fills every Float in RAM and resets metrics.
    public func wipe() {
        lock.withLock { state in
            Self.zeroFill(&state.storage)
            state.writeHead = 0
            state.totalWritten = 0
            state.lastRMS = 0
            state.lastSpeechActive = false
            state.lastActiveDate = .distantPast
        }
    }

    /// Reads raw underlying storage solely for unit-test zero-wipe verification.
    internal func _debugInspectBackingStorage() -> [Float] {
        lock.withLock { $0.storage }
    }

    private static func zeroFill(_ array: inout [Float]) {
        let byteCount = array.count * MemoryLayout<Float>.size
        guard byteCount > 0 else { return }
        array.withUnsafeMutableBytes { raw in
            if let ptr = raw.baseAddress {
                memset_s(ptr, raw.count, 0, raw.count)
            }
        }
    }
}
