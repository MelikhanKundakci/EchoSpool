import ArgmaxCore
import Foundation
import SpeakerKit

/// Pure-Swift Core ML speaker diarization backend powered by Argmax SpeakerKit (Pyannote).
public actor SpeakerKitEngine: DiarizationBackend {
    private let diarizationRootURL: URL
    private let onModelStateChanged: (@Sendable () -> Void)?
    private var speakerKit: SpeakerKit?

    public init(diarizationRootURL: URL, onModelStateChanged: (@Sendable () -> Void)? = nil) {
        self.diarizationRootURL = diarizationRootURL
        self.onModelStateChanged = onModelStateChanged
    }

    public func unload() async {
        await speakerKit?.unloadModels()
        speakerKit = nil
    }

    public func downloadModels() async throws {
        _ = try await ensureLoaded()
    }

    public func diarize(samples: [Float]) async throws -> [SpeakerTurn] {
        guard !samples.isEmpty else { return [] }
        let kit = try await ensureLoaded()
        let options = PyannoteDiarizationOptions(
            minActiveOffset: 0.0,
            useExclusiveReconciliation: true
        )
        let result = try await kit.diarize(audioArray: samples, options: options)
        onModelStateChanged?()

        return result.segments.compactMap { seg in
            guard let speakerID = seg.speaker.speakerId else { return nil }
            return SpeakerTurn(
                startTime: TimeInterval(seg.startTime),
                endTime: TimeInterval(max(seg.startTime, seg.endTime)),
                speakerID: speakerID
            )
        }
    }

    private func ensureLoaded() async throws -> SpeakerKit {
        if let speakerKit {
            return speakerKit
        }
        try FileManager.default.createDirectory(at: diarizationRootURL, withIntermediateDirectories: true)
        let downloadConfig = ModelDownloadConfig(
            downloadBase: diarizationRootURL.path,
            modelRepo: "argmaxinc/speakerkit-coreml"
        )
        let config = PyannoteConfig(
            modelDownloadConfig: downloadConfig,
            download: true,
            load: true,
            verbose: false,
            logLevel: .none
        )
        let kit = try await SpeakerKit(config)
        self.speakerKit = kit
        onModelStateChanged?()
        return kit
    }
}
