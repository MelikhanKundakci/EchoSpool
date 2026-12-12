import CoreML
import Foundation
import WhisperKit

public enum WhisperKitEngineError: Error, LocalizedError {
    case modelNotDownloaded(WhisperModelPreset)

    public var errorDescription: String? {
        switch self {
        case .modelNotDownloaded(let preset):
            return "Whisper model \"\(preset.displayName)\" is not downloaded yet. Open Settings → Models to download it."
        }
    }
}

/// On-device Core ML / Apple Neural Engine WhisperKit transcription engine tuned for low-latency Rewind.
public actor WhisperKitEngine: TranscriptionBackend {
    private let modelManager: EchoSpoolModelManager
    private let settings: SettingsStore

    private var loadedPreset: WhisperModelPreset?
    private var loadedFolderPath: String?
    private var whisperKit: WhisperKit?

    public init(modelManager: EchoSpoolModelManager, settings: SettingsStore) {
        self.modelManager = modelManager
        self.settings = settings
    }

    public func preloadIfInstalled() async {
        _ = try? await ensureLoaded()
    }

    public func unload() async {
        whisperKit = nil
        loadedPreset = nil
        loadedFolderPath = nil
    }

    public func transcribe(
        samples: [Float],
        language: String?,
        needWordTimestamps: Bool
    ) async throws -> RawTranscriptionOutput {
        guard !samples.isEmpty else {
            return RawTranscriptionOutput(text: "", detectedLanguage: language, segments: [])
        }

        let kit = try await ensureLoaded()

        // Detect language ONCE up front on up to 30s of speech before parallel chunking,
        // so VAD sub-chunks never race or detect conflicting languages independently.
        var resolvedLanguage = language
        var confidentDetection = (language != nil)

        if resolvedLanguage == nil {
            let maxDetectSamples = Int(AudioRingBuffer.sampleRate * 30)
            let detectSlice = samples.count > maxDetectSamples ? Array(samples.prefix(maxDetectSamples)) : samples
            if let detected = try? await kit.detectLangauge(audioArray: detectSlice) {
                let rawProb = detected.langProbs[detected.language]
                let linearProb: Double
                if let rawProb {
                    linearProb = rawProb <= 0 ? exp(Double(rawProb)) : Double(rawProb)
                } else {
                    linearProb = 0
                }
                if !detected.language.isEmpty && (linearProb >= 0.35 || rawProb == nil) {
                    resolvedLanguage = detected.language
                    confidentDetection = true
                }
            }
        }

        let useVADChunking = confidentDetection && samples.count > Int(AudioRingBuffer.sampleRate * 25)
        let options = DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: resolvedLanguage,
            temperature: 0.0,
            temperatureFallbackCount: 2,
            usePrefillPrompt: true,
            detectLanguage: !confidentDetection,
            skipSpecialTokens: true,
            wordTimestamps: needWordTimestamps,
            concurrentWorkerCount: useVADChunking ? 2 : 1,
            chunkingStrategy: useVADChunking ? .vad : nil
        )

        let results = try await kit.transcribe(audioArray: samples, decodeOptions: options)
        let detectedLang = resolvedLanguage ?? results.first?.language

        var rawSegments: [RawTranscriptSegment] = []
        var fullTexts: [String] = []

        for result in results {
            for seg in result.segments {
                let cleaned = Self.cleanWhisperText(seg.text)
                guard !cleaned.isEmpty else { continue }

                let rawWords: [RawWordTiming]
                if needWordTimestamps, let words = seg.words {
                    rawWords = words.compactMap { w in
                        let cleanWord = Self.cleanWhisperText(w.word)
                        guard !cleanWord.isEmpty else { return nil }
                        return RawWordTiming(
                            word: w.word.replacingOccurrences(of: #"<\|[^|]+\|>"#, with: "", options: .regularExpression),
                            start: TimeInterval(w.start),
                            end: TimeInterval(max(w.start, w.end))
                        )
                    }
                } else {
                    rawWords = []
                }

                rawSegments.append(
                    RawTranscriptSegment(
                        start: TimeInterval(seg.start),
                        end: TimeInterval(max(seg.start, seg.end)),
                        text: cleaned,
                        words: rawWords
                    )
                )
                fullTexts.append(cleaned)
            }
        }

        return RawTranscriptionOutput(
            text: fullTexts.joined(separator: " "),
            detectedLanguage: detectedLang,
            segments: rawSegments
        )
    }

    private func ensureLoaded() async throws -> WhisperKit {
        let (preset, folder) = await MainActor.run { () -> (WhisperModelPreset, URL?) in
            let p = settings.selectedModelPreset
            return (p, modelManager.installedFolder(for: p))
        }

        guard let folder else {
            throw WhisperKitEngineError.modelNotDownloaded(preset)
        }

        if let whisperKit, loadedPreset == preset, loadedFolderPath == folder.path {
            return whisperKit
        }

        let computeOptions = ModelComputeOptions(
            melCompute: .cpuAndGPU,
            audioEncoderCompute: .cpuAndNeuralEngine,
            textDecoderCompute: .cpuAndNeuralEngine
        )

        let config = WhisperKitConfig(
            modelFolder: folder.path,
            computeOptions: computeOptions,
            verbose: false,
            logLevel: .none,
            prewarm: false,
            load: true,
            download: false
        )
        let kit = try await WhisperKit(config)
        self.whisperKit = kit
        self.loadedPreset = preset
        self.loadedFolderPath = folder.path
        return kit
    }

    public static func cleanWhisperText(_ input: String) -> String {
        let withoutTokens = input.replacingOccurrences(
            of: #"<\|[^|]+\|>"#,
            with: "",
            options: .regularExpression
        )
        return withoutTokens.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
