import AVFoundation
import SwiftUI

@MainActor
final class WaveformAudioPlayerController: ObservableObject {
    @Published var isPlaying: Bool = false
    @Published var currentTime: TimeInterval = 0
    @Published var duration: TimeInterval = 0
    @Published var waveformBars: [CGFloat] = []

    private var samples: [Float] = []
    private var sampleRate: Double = 16_000
    private var engine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var playbackTimer: Timer?
    private var playbackStartSample: Int = 0
    private var playbackSessionID: UUID = UUID()
    private var startedWallTime: Date?

    func load(samples: [Float], sampleRate: Double = 16_000) {
        stop()
        self.samples = samples
        self.sampleRate = sampleRate
        self.duration = sampleRate > 0 ? TimeInterval(samples.count) / sampleRate : 0
        self.currentTime = 0
        self.playbackStartSample = 0
        self.waveformBars = Self.computeBars(from: samples, barCount: 72)
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play(fromTime: currentTime >= duration - 0.05 ? 0 : currentTime)
        }
    }

    func seek(to fraction: Double) {
        let clamped = min(1.0, max(0.0, fraction))
        let targetTime = clamped * duration
        currentTime = targetTime
        if isPlaying {
            play(fromTime: targetTime)
        } else {
            playbackStartSample = Int((targetTime * sampleRate).rounded())
        }
    }

    func stop() {
        playbackTimer?.invalidate()
        playbackTimer = nil
        playerNode?.stop()
        engine?.stop()
        engine = nil
        playerNode = nil
        isPlaying = false
        playbackSessionID = UUID()
    }

    private func pause() {
        let elapsed = currentTime
        stop()
        currentTime = elapsed
        playbackStartSample = Int((elapsed * sampleRate).rounded())
    }

    private func play(fromTime time: TimeInterval) {
        stop()
        guard !samples.isEmpty, sampleRate > 0 else { return }

        let startSample = min(samples.count - 1, max(0, Int((time * sampleRate).rounded())))
        let remainingCount = samples.count - startSample
        guard remainingCount > 0 else { return }

        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let pcmBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(remainingCount)),
              let channelPtr = pcmBuffer.floatChannelData?[0]
        else { return }

        pcmBuffer.frameLength = AVAudioFrameCount(remainingCount)
        samples.withUnsafeBufferPointer { src in
            if let base = src.baseAddress {
                channelPtr.update(from: base.advanced(by: startSample), count: remainingCount)
            }
        }

        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)

        do {
            try engine.start()
        } catch {
            return
        }

        let sessionID = UUID()
        self.playbackSessionID = sessionID
        self.engine = engine
        self.playerNode = node
        self.playbackStartSample = startSample
        self.startedWallTime = Date()
        self.currentTime = time
        self.isPlaying = true

        node.scheduleBuffer(pcmBuffer, at: nil, options: []) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.playbackSessionID == sessionID else { return }
                self.stop()
                self.currentTime = self.duration
            }
        }
        node.play()

        playbackTimer = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isPlaying, let startWall = self.startedWallTime else { return }
                let offsetTime = TimeInterval(self.playbackStartSample) / self.sampleRate
                self.currentTime = min(self.duration, offsetTime + Date().timeIntervalSince(startWall))
            }
        }
    }

    private static func computeBars(from samples: [Float], barCount: Int) -> [CGFloat] {
        guard !samples.isEmpty, barCount > 0 else {
            return Array(repeating: 0.1, count: barCount)
        }
        let step = max(1, samples.count / barCount)
        var bars: [CGFloat] = []
        bars.reserveCapacity(barCount)

        for i in 0..<barCount {
            let start = i * step
            if start >= samples.count {
                bars.append(0.08)
                continue
            }
            let end = min(samples.count, start + step)
            var peak: Float = 0
            for idx in start..<end {
                let absVal = abs(samples[idx])
                if absVal > peak { peak = absVal }
            }
            let scaled = CGFloat(min(1.0, max(0.08, Double(peak) * 2.4)))
            bars.append(scaled)
        }
        return bars
    }
}

struct MiniWaveformPlayer: View {
    let samples: [Float]
    let sampleRate: Double

    @StateObject private var player = WaveformAudioPlayerController()

    private var progressFraction: Double {
        guard player.duration > 0 else { return 0 }
        return min(1.0, max(0.0, player.currentTime / player.duration))
    }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                player.togglePlayPause()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .background(Color.accentColor.opacity(0.18), in: Circle())
                    .foregroundStyle(Color.accentColor)
            }
            .buttonStyle(.plain)
            .disabled(samples.isEmpty)

            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(Array(player.waveformBars.enumerated()), id: \.offset) { idx, barHeight in
                        let barFraction = Double(idx) / Double(max(1, player.waveformBars.count - 1))
                        let isPlayed = barFraction <= progressFraction
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(isPlayed ? Color.teal : Color.primary.opacity(0.22))
                            .frame(maxWidth: .infinity)
                            .frame(height: max(3, geo.size.height * barHeight))
                    }
                }
                .frame(maxHeight: .infinity, alignment: .center)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard geo.size.width > 0 else { return }
                            let frac = value.location.x / geo.size.width
                            player.seek(to: frac)
                        }
                )
            }
            .frame(height: 28)

            Text("\(formatTime(player.currentTime)) / \(formatTime(player.duration))")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(minWidth: 74, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onAppear {
            player.load(samples: samples, sampleRate: sampleRate)
        }
        .onChange(of: samples.count) { _, _ in
            player.load(samples: samples, sampleRate: sampleRate)
        }
        .onDisappear {
            player.stop()
        }
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
