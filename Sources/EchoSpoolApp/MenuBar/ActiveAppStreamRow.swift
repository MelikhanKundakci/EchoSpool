import AppKit
import EchoSpoolCore
import SwiftUI

struct ActiveAppStreamRow: View {
    let stream: AudioStreamInfo
    let onRewind: () -> Void
    let onIgnoreToggle: (() -> Void)?

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            streamIcon
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(stream.name)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)

                    if stream.isSpeechActive {
                        Circle()
                            .fill(Color.teal)
                            .frame(width: 6, height: 6)
                    }
                    if stream.silentZeroWarning {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.orange)
                    }
                }

                HStack(spacing: 6) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.secondary.opacity(0.16))
                            Capsule()
                                .fill(stream.id == .microphone ? Color.green.opacity(0.75) : Color.accentColor.opacity(0.8))
                                .frame(width: max(2, geo.size.width * stream.fillProgress))
                        }
                    }
                    .frame(height: 3.5)

                    Text("\(Int(stream.filledSeconds.rounded()))s/\(Int(stream.maxSeconds.rounded()))s")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            Spacer(minLength: 4)

            AudioLevelMeterView(rmsLevel: stream.rmsLevel, isSpeechActive: stream.isSpeechActive)

            if let onIgnoreToggle, stream.bundleID != nil {
                Button(action: onIgnoreToggle) {
                    Image(systemName: stream.isMutedOrIgnored ? "speaker.slash.fill" : "speaker.wave.2")
                        .font(.system(size: 11))
                        .foregroundStyle(stream.isMutedOrIgnored ? .orange : .secondary)
                }
                .buttonStyle(.plain)
                .help(stream.isMutedOrIgnored ? "Unignore app" : "Ignore & stop buffering this app")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.06) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onRewind)
        .help("Click to rewind & transcribe \(stream.name)")
    }

    @ViewBuilder
    private var streamIcon: some View {
        if let data = stream.iconPNGData, let nsImage = NSImage(data: data) {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        } else if stream.id == .microphone {
            Image(systemName: "mic.circle.fill")
                .resizable()
                .foregroundStyle(.teal)
        } else {
            Image(systemName: "waveform.circle.fill")
                .resizable()
                .foregroundStyle(.indigo)
        }
    }
}
