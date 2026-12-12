import AVFoundation
import Foundation

/// Optional synchronized microphone channel storing local user speech ("You")
/// in its own 16 kHz Mono Float32 RAM ring buffer.
public final class MicCaptureEngine: @unchecked Sendable {
    public let ringBuffer: AudioRingBuffer

    private let queue = DispatchQueue(label: "com.melikhankundakci.echospool.micCapture", qos: .userInitiated)
    private let resampler = AudioResampler(sourceSampleRate: 48_000, targetSampleRate: 16_000)
    private var engine: AVAudioEngine?
    private var configObserver: NSObjectProtocol?
    private var isPaused = false
    private var isRunning = false

    public init(bufferDurationSeconds: Int) {
        self.ringBuffer = AudioRingBuffer(durationSeconds: bufferDurationSeconds)
    }

    deinit {
        stop()
    }

    public static var authorizationStatus: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }

    public static func requestPermissionIfNeeded() async -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    public func start() {
        queue.async { [weak self] in
            self?.startLocked()
        }
    }

    public func stop() {
        queue.sync {
            stopLocked()
        }
    }

    public func setPaused(_ paused: Bool) {
        queue.async { [weak self] in
            self?.isPaused = paused
        }
    }

    public func resizeBuffer(durationSeconds: Int) {
        ringBuffer.resize(durationSeconds: durationSeconds)
    }

    public func wipeBuffer() {
        ringBuffer.wipe()
    }

    private func startLocked() {
        guard !isRunning else { return }
        guard Self.authorizationStatus == .authorized else { return }

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return }

        resampler.updateSourceSampleRate(format.sampleRate)
        let channels = Int(format.channelCount)

        inputNode.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            guard let self, !self.isPaused else { return }
            let frameCount = Int(buffer.frameLength)
            guard frameCount > 0, let channelData = buffer.floatChannelData else { return }

            var mono = [Float](repeating: 0, count: frameCount)
            if channels == 1 {
                let src = channelData[0]
                mono.withUnsafeMutableBufferPointer { dst in
                    dst.baseAddress?.update(from: src, count: frameCount)
                }
            } else {
                let inv = 1.0 / Float(channels)
                for i in 0..<frameCount {
                    var sum: Float = 0
                    for ch in 0..<channels {
                        sum += channelData[ch][i]
                    }
                    mono[i] = sum * inv
                }
            }

            let resampled = self.resampler.resample(mono)
            if !resampled.isEmpty {
                self.ringBuffer.append(resampled)
            }
        }

        do {
            try engine.start()
            self.engine = engine
            self.isRunning = true

            configObserver = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange,
                object: engine,
                queue: nil
            ) { [weak self] _ in
                self?.queue.async {
                    guard let self, self.isRunning else { return }
                    self.stopLocked()
                    self.startLocked()
                }
            }
        } catch {
            inputNode.removeTap(onBus: 0)
            self.engine = nil
            self.isRunning = false
        }
    }

    private func stopLocked() {
        if let observer = configObserver {
            NotificationCenter.default.removeObserver(observer)
            configObserver = nil
        }
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            self.engine = nil
        }
        isRunning = false
    }
}
