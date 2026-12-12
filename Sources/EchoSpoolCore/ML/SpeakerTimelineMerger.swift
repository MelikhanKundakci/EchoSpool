import Foundation

/// Pure deterministic timeline alignment and speaker-label normalizer.
/// Supports word-level speaker splitting when word timings are available so mid-segment
/// speaker switches inside Whisper segments produce accurate Speaker A / Speaker B turns.
public enum SpeakerTimelineMerger {
    /// Aligns remote segments with diarization turns and merges optional local microphone ("You") segments.
    public static func merge(
        remoteSegments: [RawTranscriptSegment],
        speakerTurns: [SpeakerTurn],
        micSegments: [RawTranscriptSegment] = [],
        totalWindowDuration: TimeInterval,
        assignFallbackSpeakerWhenDiarizing: Bool
    ) -> [TranscriptSegment] {
        var clusterToLabel: [Int: String] = [:]

        func labelForCluster(_ clusterID: Int) -> String {
            if let existing = clusterToLabel[clusterID] {
                return existing
            }
            let index = clusterToLabel.count
            let label: String
            if index < 26 {
                let scalar = UnicodeScalar(65 + index)! // A, B, C...
                label = "Speaker \(Character(scalar))"
            } else {
                label = "Speaker \(index + 1)"
            }
            clusterToLabel[clusterID] = label
            return label
        }

        // First expand any segment that has word timings when speakerTurns is non-empty
        var taggedRemote: [(start: TimeInterval, end: TimeInterval, speaker: String?, text: String)] = []
        taggedRemote.reserveCapacity(remoteSegments.count)

        for seg in remoteSegments {
            if !speakerTurns.isEmpty && !seg.words.isEmpty {
                let split = splitSegmentByWordSpeakers(segment: seg, turns: speakerTurns)
                for chunk in split {
                    let label = chunk.speakerID.map { labelForCluster($0) }
                        ?? (assignFallbackSpeakerWhenDiarizing ? "Speaker A" : nil)
                    taggedRemote.append((chunk.start, chunk.end, label, chunk.text))
                }
            } else {
                let speakerLabel: String?
                if speakerTurns.isEmpty {
                    speakerLabel = assignFallbackSpeakerWhenDiarizing ? "Speaker A" : (micSegments.isEmpty ? nil : "Remote")
                } else if let bestCluster = bestOverlappingSpeakerID(start: seg.start, end: seg.end, turns: speakerTurns) {
                    speakerLabel = labelForCluster(bestCluster)
                } else {
                    speakerLabel = assignFallbackSpeakerWhenDiarizing ? "Speaker A" : nil
                }
                taggedRemote.append((seg.start, seg.end, speakerLabel, seg.text))
            }
        }

        // Merge consecutive remote segments from the same speaker separated by a tiny gap (< 0.4s)
        var coalescedRemote: [(start: TimeInterval, end: TimeInterval, speaker: String?, text: String)] = []
        for item in taggedRemote {
            if let last = coalescedRemote.last,
               last.speaker == item.speaker,
               item.start - last.end <= 0.4,
               last.text.count + item.text.count < 260
            {
                let combinedText = joinWordText(last.text, item.text)
                coalescedRemote[coalescedRemote.count - 1] = (last.start, max(last.end, item.end), last.speaker, combinedText)
            } else {
                coalescedRemote.append(item)
            }
        }

        var merged: [TranscriptSegment] = []
        merged.reserveCapacity(coalescedRemote.count + micSegments.count)

        for item in coalescedRemote {
            let offsetFromEnd = min(0, -(totalWindowDuration - item.start))
            merged.append(
                TranscriptSegment(
                    startTime: item.start,
                    endTime: item.end,
                    relativeOffsetFromEnd: offsetFromEnd,
                    speakerLabel: item.speaker,
                    text: item.text,
                    isLocalUser: false
                )
            )
        }

        for micSeg in micSegments {
            let offsetFromEnd = min(0, -(totalWindowDuration - micSeg.start))
            merged.append(
                TranscriptSegment(
                    startTime: micSeg.start,
                    endTime: micSeg.end,
                    relativeOffsetFromEnd: offsetFromEnd,
                    speakerLabel: "You",
                    text: micSeg.text,
                    isLocalUser: true
                )
            )
        }

        merged.sort { lhs, rhs in
            if abs(lhs.startTime - rhs.startTime) > 0.001 {
                return lhs.startTime < rhs.startTime
            }
            if lhs.isLocalUser != rhs.isLocalUser {
                return !lhs.isLocalUser
            }
            return lhs.endTime < rhs.endTime
        }

        return merged
    }

    private struct WordSpeakerSpan {
        let start: TimeInterval
        let end: TimeInterval
        let speakerID: Int?
        let text: String
    }

    private static func splitSegmentByWordSpeakers(
        segment: RawTranscriptSegment,
        turns: [SpeakerTurn]
    ) -> [WordSpeakerSpan] {
        var wordSpeakers: [Int?] = segment.words.map { word in
            bestOverlappingSpeakerID(start: word.start, end: word.end, turns: turns, maxNearestGap: 0.4)
        }

        // Smooth isolated 1-word speaker flickers (A, B, A -> A, A, A)
        if wordSpeakers.count >= 3 {
            for i in 1..<(wordSpeakers.count - 1) {
                if let prev = wordSpeakers[i - 1],
                   let next = wordSpeakers[i + 1],
                   prev == next,
                   wordSpeakers[i] != prev
                {
                    wordSpeakers[i] = prev
                }
            }
        }

        var spans: [WordSpeakerSpan] = []
        var currentSpeaker = wordSpeakers.first ?? nil
        var currentStart = segment.words.first?.start ?? segment.start
        var currentEnd = segment.words.first?.end ?? segment.end
        var currentWords: [String] = []

        for (idx, word) in segment.words.enumerated() {
            let spk = wordSpeakers[idx]
            if idx == 0 {
                currentSpeaker = spk
                currentStart = word.start
                currentEnd = word.end
                currentWords = [word.word]
            } else if spk == currentSpeaker {
                currentEnd = max(currentEnd, word.end)
                currentWords.append(word.word)
            } else {
                let text = normalizeJoinedWords(currentWords)
                if !text.isEmpty {
                    spans.append(WordSpeakerSpan(start: currentStart, end: currentEnd, speakerID: currentSpeaker, text: text))
                }
                currentSpeaker = spk
                currentStart = word.start
                currentEnd = word.end
                currentWords = [word.word]
            }
        }

        let tailText = normalizeJoinedWords(currentWords)
        if !tailText.isEmpty {
            spans.append(WordSpeakerSpan(start: currentStart, end: currentEnd, speakerID: currentSpeaker, text: tailText))
        }

        return spans.isEmpty
            ? [WordSpeakerSpan(start: segment.start, end: segment.end, speakerID: nil, text: segment.text)]
            : spans
    }

    private static func normalizeJoinedWords(_ words: [String]) -> String {
        let joined = words.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !joined.isEmpty {
            return joined
        }
        return ""
    }

    private static func joinWordText(_ a: String, _ b: String) -> String {
        let left = a.trimmingCharacters(in: .whitespacesAndNewlines)
        let right = b.trimmingCharacters(in: .whitespacesAndNewlines)
        if left.isEmpty { return right }
        if right.isEmpty { return left }
        return "\(left) \(right)"
    }

    private static func bestOverlappingSpeakerID(
        start: TimeInterval,
        end: TimeInterval,
        turns: [SpeakerTurn],
        maxNearestGap: TimeInterval = .greatestFiniteMagnitude
    ) -> Int? {
        var overlapBySpeaker: [Int: TimeInterval] = [:]
        for turn in turns {
            let overlapStart = max(start, turn.startTime)
            let overlapEnd = min(end, turn.endTime)
            let overlap = overlapEnd - overlapStart
            if overlap > 0 {
                overlapBySpeaker[turn.speakerID, default: 0] += overlap
            }
        }

        if let best = overlapBySpeaker.max(by: { lhs, rhs in
            if abs(lhs.value - rhs.value) > 0.0001 {
                return lhs.value < rhs.value
            }
            return lhs.key > rhs.key
        }) {
            return best.key
        }

        let mid = (start + end) * 0.5
        var bestTurn: SpeakerTurn?
        var bestDist = TimeInterval.greatestFiniteMagnitude
        for turn in turns {
            let dist: TimeInterval
            if mid < turn.startTime {
                dist = turn.startTime - mid
            } else if mid > turn.endTime {
                dist = mid - turn.endTime
            } else {
                dist = 0
            }
            if dist < bestDist {
                bestDist = dist
                bestTurn = turn
            }
        }

        if bestDist <= maxNearestGap {
            return bestTurn?.speakerID
        }
        return nil
    }
}
