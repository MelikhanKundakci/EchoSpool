import EchoSpoolCore
import SwiftUI

struct TranscriptView: View {
    let result: RewindResult?
    let searchQuery: String
    let isTranscribing: Bool
    let errorMessage: String?
    let isSelectedModelInstalled: Bool
    let selectedModelName: String
    let downloadProgress: Double?
    let onDownloadModel: () -> Void
    var useSnapshotRendering: Bool = false

    private var filteredSegments: [TranscriptSegment] {
        guard let segments = result?.segments else { return [] }
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return segments }
        return segments.filter {
            $0.text.localizedCaseInsensitiveContains(query) ||
            ($0.speakerLabel?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    var body: some View {
        Group {
            if !isSelectedModelInstalled {
                modelMissingState
            } else if isTranscribing && (result?.segments.isEmpty ?? true) {
                transcribingState
            } else if let errorMessage, (result?.segments.isEmpty ?? true) {
                errorState(message: errorMessage)
            } else if let result, result.noSpeechDetected {
                noSpeechState(lookbackSeconds: Int(result.lookbackSeconds.rounded()))
            } else if filteredSegments.isEmpty {
                emptyFilterState
            } else if useSnapshotRendering {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(filteredSegments) { segment in
                        segmentRow(segment)
                    }
                }
                .padding(.vertical, 4)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(filteredSegments) { segment in
                            segmentRow(segment)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func segmentRow(_ segment: TranscriptSegment) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(segment.formattedRelativeTimestamp)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 48, alignment: .leading)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                if let speaker = segment.speakerLabel {
                    Text(speaker)
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(speakerColor(for: speaker, isLocal: segment.isLocalUser).opacity(0.18), in: Capsule())
                        .foregroundStyle(speakerColor(for: speaker, isLocal: segment.isLocalUser))
                }

                highlightedText(segment.text, query: searchQuery)
                    .font(.system(size: 13))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func highlightedText(_ text: String, query: String) -> Text {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let range = text.range(of: trimmed, options: .caseInsensitive)
        else {
            return Text(text)
        }
        let prefix = String(text[..<range.lowerBound])
        let match = String(text[range])
        let suffix = String(text[range.upperBound...])
        return Text(prefix) + Text(match).bold().foregroundColor(.teal) + Text(suffix)
    }

    private func speakerColor(for label: String, isLocal: Bool) -> Color {
        if isLocal || label == "You" { return .teal }
        if label.hasSuffix("A") { return .indigo }
        if label.hasSuffix("B") { return .orange }
        if label.hasSuffix("C") { return .pink }
        return .blue
    }

    private var modelMissingState: some View {
        VStack(spacing: 10) {
            Image(systemName: "arrow.down.circle")
                .font(.system(size: 28))
                .foregroundStyle(.teal)
            Text("WhisperKit \"\(selectedModelName)\" model not downloaded")
                .font(.system(size: 13.5, weight: .semibold))
            Text("Download once to transcribe completely offline on your Apple Neural Engine.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)

            if let progress = downloadProgress {
                ProgressView(value: progress)
                    .frame(width: 220)
                Text("Downloading… \(Int((progress * 100).rounded()))%")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            } else {
                Button("Download \(selectedModelName) Model") {
                    onDownloadModel()
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
            }
        }
        .padding()
    }

    private var transcribingState: some View {
        VStack(spacing: 10) {
            ProgressView()
                .controlSize(.regular)
            Text("Transcribing on-device with WhisperKit…")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }

    private func noSpeechState(lookbackSeconds: Int) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "waveform.slash")
                .font(.system(size: 24))
                .foregroundStyle(.secondary)
            Text("No speech detected in the last \(lookbackSeconds)s")
                .font(.system(size: 13, weight: .medium))
            Text("VAD silence trimming skipped WhisperKit inference. Try a longer lookback chip above.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
    }

    private func errorState(message: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 24))
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .padding()
    }

    private var emptyFilterState: some View {
        Text(searchQuery.isEmpty ? "Select a stream or press Rewind to transcribe." : "No segments match \"\(searchQuery)\".")
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
    }
}
