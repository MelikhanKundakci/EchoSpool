import Foundation
import os

public struct CachedTranscriptSegment: Hashable, Sendable {
    public let wallStartDate: Date
    public let wallEndDate: Date
    public let text: String
    public let detectedLanguage: String?

    public init(wallStartDate: Date, wallEndDate: Date, text: String, detectedLanguage: String?) {
        self.wallStartDate = wallStartDate
        self.wallEndDate = wallEndDate
        self.text = text
        self.detectedLanguage = detectedLanguage
    }
}

public struct RollingTranscriptSlice: Sendable {
    public let cachedSegments: [RawTranscriptSegment]
    public let uncoveredTailSeconds: TimeInterval
    public let detectedLanguage: String?

    public init(cachedSegments: [RawTranscriptSegment], uncoveredTailSeconds: TimeInterval, detectedLanguage: String?) {
        self.cachedSegments = cachedSegments
        self.uncoveredTailSeconds = uncoveredTailSeconds
        self.detectedLanguage = detectedLanguage
    }
}

/// RAM-only rolling transcript cache per stream so long rewinds (e.g., 2m–5m)
/// only need to transcribe the final uncovered tail seconds.
public final class RollingTranscriptBuffer: @unchecked Sendable {
    private struct StreamState {
        var segments: [CachedTranscriptSegment] = []
        var lastTranscribedWallDate: Date?
        var detectedLanguage: String?
    }

    private let lock = OSAllocatedUnfairLock(initialState: [AudioStreamID: StreamState]())

    public init() {}

    deinit {
        wipeAll()
    }

    public func lastTranscribedDate(for streamID: AudioStreamID) -> Date? {
        lock.withLock { $0[streamID]?.lastTranscribedWallDate }
    }

    public func append(
        segments: [RawTranscriptSegment],
        for streamID: AudioStreamID,
        chunkStartWallDate: Date,
        chunkEndWallDate: Date,
        detectedLanguage: String?,
        retentionSeconds: TimeInterval
    ) {
        lock.withLock { store in
            var state = store[streamID] ?? StreamState()
            if let detectedLanguage, !detectedLanguage.isEmpty {
                state.detectedLanguage = detectedLanguage
            }

            let cutoff = chunkEndWallDate.addingTimeInterval(-max(10, retentionSeconds))
            state.segments.removeAll { $0.wallEndDate < cutoff }

            for seg in segments {
                let wallStart = chunkStartWallDate.addingTimeInterval(seg.start)
                let wallEnd = chunkStartWallDate.addingTimeInterval(max(seg.start, seg.end))
                let trimmedText = seg.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmedText.isEmpty else { continue }

                // Skip duplicate boundary utterance if heavily overlapping the previous cached segment
                if let last = state.segments.last,
                   wallStart < last.wallEndDate.addingTimeInterval(0.35),
                   last.text.caseInsensitiveCompare(trimmedText) == .orderedSame
                {
                    continue
                }

                state.segments.append(
                    CachedTranscriptSegment(
                        wallStartDate: wallStart,
                        wallEndDate: wallEnd,
                        text: trimmedText,
                        detectedLanguage: detectedLanguage ?? state.detectedLanguage
                    )
                )
            }

            if let prev = state.lastTranscribedWallDate {
                state.lastTranscribedWallDate = max(prev, chunkEndWallDate)
            } else {
                state.lastTranscribedWallDate = chunkEndWallDate
            }

            store[streamID] = state
        }
    }

    public func slice(
        for streamID: AudioStreamID,
        lastSeconds: TimeInterval,
        now: Date = Date()
    ) -> RollingTranscriptSlice {
        guard lastSeconds > 0 else {
            return RollingTranscriptSlice(cachedSegments: [], uncoveredTailSeconds: 0, detectedLanguage: nil)
        }

        return lock.withLock { store in
            guard let state = store[streamID],
                  let lastDate = state.lastTranscribedWallDate
            else {
                return RollingTranscriptSlice(cachedSegments: [], uncoveredTailSeconds: lastSeconds, detectedLanguage: nil)
            }

            let tailSeconds = max(0, now.timeIntervalSince(lastDate))
            let windowStart = now.addingTimeInterval(-lastSeconds)

            // If cache hasn't covered any meaningful prefix of the requested window, fall back cleanly
            guard lastDate > windowStart, tailSeconds < lastSeconds - 2.0 else {
                return RollingTranscriptSlice(cachedSegments: [], uncoveredTailSeconds: lastSeconds, detectedLanguage: state.detectedLanguage)
            }

            let shifted: [RawTranscriptSegment] = state.segments.compactMap { seg in
                guard seg.wallEndDate > windowStart, seg.wallStartDate < lastDate else { return nil }
                let relStart = max(0, seg.wallStartDate.timeIntervalSince(windowStart))
                let relEnd = min(lastSeconds, max(relStart, seg.wallEndDate.timeIntervalSince(windowStart)))
                return RawTranscriptSegment(start: relStart, end: relEnd, text: seg.text)
            }

            return RollingTranscriptSlice(
                cachedSegments: shifted,
                uncoveredTailSeconds: tailSeconds,
                detectedLanguage: state.detectedLanguage
            )
        }
    }

    public func wipe(streamID: AudioStreamID) {
        lock.withLock { store in
            store.removeValue(forKey: streamID)
        }
    }

    public func wipeAll() {
        lock.withLock { store in
            store.removeAll()
        }
    }
}
