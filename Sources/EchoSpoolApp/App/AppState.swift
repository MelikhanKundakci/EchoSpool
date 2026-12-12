import AppKit
import Combine
import EchoSpoolCore
import Foundation

@MainActor
public final class AppState: ObservableObject {
    public let settings: SettingsStore
    public let modelManager: EchoSpoolModelManager
    public let tapCoordinator: TapCoordinator
    public let whisperEngine: WhisperKitEngine
    public let speakerKitEngine: SpeakerKitEngine
    public let rollingCache: RollingTranscriptBuffer
    public let liveTranscriptionCoordinator: LiveTranscriptionCoordinator
    public let rewindPipeline: RewindPipeline
    public let recapEngine: RecapEngine
    public let hotkeyManager: HotkeyManager

    @Published public var isHUDVisible: Bool = false
    @Published public var isHUDWindowPinnedOnTop: Bool = true {
        didSet { onPinOnTopChanged?(isHUDWindowPinnedOnTop) }
    }
    @Published public var selectedStreamID: AudioStreamID?
    @Published public var selectedLookback: LookbackPreset = .twoMinutes
    @Published public var currentRewindResult: RewindResult?
    @Published public var isTranscribing: Bool = false
    @Published public var isGeneratingRecap: Bool = false
    @Published public var isDownloadingDiarization: Bool = false
    @Published public var hudErrorMessage: String?
    @Published public var transcriptSearchQuery: String = ""
    @Published public var showSearchField: Bool = false
    @Published public var toastMessage: String?

    /// Preview override streams used only by headless marketing media rendering.
    @Published public var previewStreamsOverride: [AudioStreamInfo]?
    @Published public var previewRAMOverride: String?
    @Published public var previewModelInstalledOverride: Bool?

    public var onShowHUDRequested: (() -> Void)?
    public var onHideHUDRequested: (() -> Void)?
    public var onOpenSettingsRequested: (() -> Void)?
    public var onPinOnTopChanged: ((Bool) -> Void)?

    private var activeRewindTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []

    public init() {
        let settings = SettingsStore()
        let modelManager = EchoSpoolModelManager()
        let tapCoordinator = TapCoordinator(settings: settings)
        let whisperEngine = WhisperKitEngine(modelManager: modelManager, settings: settings)
        let speakerKitEngine = SpeakerKitEngine(diarizationRootURL: modelManager.diarizationRootURL) {
            Task { @MainActor in
                modelManager.refreshInstalledState()
            }
        }
        let rollingCache = RollingTranscriptBuffer()
        let liveCoordinator = LiveTranscriptionCoordinator(
            tapCoordinator: tapCoordinator,
            settings: settings,
            modelManager: modelManager,
            transcriptionBackend: whisperEngine,
            rollingCache: rollingCache
        )
        let rewindPipeline = RewindPipeline(
            transcriptionBackend: whisperEngine,
            diarizationBackend: speakerKitEngine
        )

        self.settings = settings
        self.modelManager = modelManager
        self.tapCoordinator = tapCoordinator
        self.whisperEngine = whisperEngine
        self.speakerKitEngine = speakerKitEngine
        self.rollingCache = rollingCache
        self.liveTranscriptionCoordinator = liveCoordinator
        self.rewindPipeline = rewindPipeline
        self.recapEngine = RecapEngine()
        self.hotkeyManager = HotkeyManager()

        tapCoordinator.onBuffersWiped = { [weak rollingCache] in
            rollingCache?.wipeAll()
        }

        clampLookbackToBuffer()
        bindUpdates()
        registerHotkey()
        tapCoordinator.start()
        liveCoordinator.start()

        // Warm WhisperKit weights on launch so first Rewind is fast
        Task.detached(priority: .utility) {
            await whisperEngine.preloadIfInstalled()
        }
    }

    /// Headless preview initializer used by `MarketingMediaRenderer` without starting HAL taps or hotkeys.
    internal init(forMarketingPreviewWithDefaults suiteName: String) {
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(userDefaults: defaults)
        let modelManager = EchoSpoolModelManager()
        let tapCoordinator = TapCoordinator(settings: settings)
        let whisperEngine = WhisperKitEngine(modelManager: modelManager, settings: settings)
        let speakerKitEngine = SpeakerKitEngine(diarizationRootURL: modelManager.diarizationRootURL)
        let rollingCache = RollingTranscriptBuffer()
        let liveCoordinator = LiveTranscriptionCoordinator(
            tapCoordinator: tapCoordinator,
            settings: settings,
            modelManager: modelManager,
            transcriptionBackend: whisperEngine,
            rollingCache: rollingCache
        )

        self.settings = settings
        self.modelManager = modelManager
        self.tapCoordinator = tapCoordinator
        self.whisperEngine = whisperEngine
        self.speakerKitEngine = speakerKitEngine
        self.rollingCache = rollingCache
        self.liveTranscriptionCoordinator = liveCoordinator
        self.rewindPipeline = RewindPipeline(transcriptionBackend: whisperEngine, diarizationBackend: speakerKitEngine)
        self.recapEngine = RecapEngine()
        self.hotkeyManager = HotkeyManager()
    }

    public var displayedStreams: [AudioStreamInfo] {
        previewStreamsOverride ?? tapCoordinator.activeStreams
    }

    public var menuBarIconName: String {
        if tapCoordinator.hasPermissionWarning { return "MenuBarWarning" }
        if isTranscribing { return "MenuBarTranscribing" }
        if tapCoordinator.isPaused { return "MenuBarPaused" }
        if !displayedStreams.isEmpty { return "MenuBarBuffering" }
        return "MenuBarIdle"
    }

    public var formattedRAMFootprint: String {
        if let previewRAMOverride { return previewRAMOverride }
        let mb = Double(tapCoordinator.totalRAMBytes) / (1024.0 * 1024.0)
        return String(format: "%.1f MB in RAM • 0 B on disk", mb)
    }

    public var hotkeyDisplayString: String {
        HotkeyManager.displayString(keyCode: settings.hotkeyKeyCode, modifiers: settings.hotkeyModifiers)
    }

    public func triggerRewind(for streamID: AudioStreamID? = nil) {
        let targetID = streamID ?? tapCoordinator.mostRecentlyActiveStreamID ?? displayedStreams.first?.id
        selectedStreamID = targetID
        clampLookbackToBuffer()
        isHUDVisible = true
        onShowHUDRequested?()

        if let targetID {
            runRewind(streamID: targetID, lookback: selectedLookback)
        } else {
            currentRewindResult = nil
            hudErrorMessage = "No active audio stream is currently buffered. Play audio in Teams, Discord, or Safari to begin buffering."
        }
    }

    public func refreshActiveRewind() {
        let targetID = selectedStreamID ?? tapCoordinator.mostRecentlyActiveStreamID ?? displayedStreams.first?.id
        guard let targetID else {
            triggerRewind()
            return
        }
        runRewind(streamID: targetID, lookback: selectedLookback)
    }

    public func selectStreamAndRewind(_ streamID: AudioStreamID) {
        selectedStreamID = streamID
        runRewind(streamID: streamID, lookback: selectedLookback)
    }

    public func selectLookbackAndRewind(_ preset: LookbackPreset) {
        selectedLookback = preset
        guard let targetID = selectedStreamID ?? tapCoordinator.mostRecentlyActiveStreamID else { return }
        runRewind(streamID: targetID, lookback: preset)
    }

    public func dismissHUD() {
        handleHUDClosed()
        onHideHUDRequested?()
    }

    public func handleHUDClosed() {
        activeRewindTask?.cancel()
        activeRewindTask = nil
        isTranscribing = false
        liveTranscriptionCoordinator.setSuspendedForUserRewind(false)
        isHUDVisible = false
    }

    public func setLanguageOverrideAndRewind(_ code: String?) {
        settings.languageOverride = code
        rollingCache.wipeAll()
        if isHUDVisible {
            refreshActiveRewind()
        }
    }

    public func clearCurrentTranscript() {
        activeRewindTask?.cancel()
        liveTranscriptionCoordinator.setSuspendedForUserRewind(false)
        isTranscribing = false
        currentRewindResult = nil
        hudErrorMessage = nil
        transcriptSearchQuery = ""
    }

    public func generateQuickRecap() {
        guard let result = currentRewindResult, !result.segments.isEmpty else { return }
        guard settings.recapProvider != .disabled else {
            hudErrorMessage = "Enable Quick Recap in Settings → Models to use 2-sentence recaps."
            return
        }

        isGeneratingRecap = true
        hudErrorMessage = nil

        let plain = result.plainText
        let provider = settings.recapProvider
        let endpoint = settings.localLLMEndpoint
        let model = settings.localLLMModel

        Task { [weak self] in
            guard let self else { return }
            do {
                let recap = try await recapEngine.summarize(
                    transcript: plain,
                    provider: provider,
                    localEndpoint: endpoint,
                    localModel: model
                )
                self.currentRewindResult = self.currentRewindResult?.updatingRecap(recap)
            } catch {
                self.hudErrorMessage = error.localizedDescription
            }
            self.isGeneratingRecap = false
        }
    }

    public func downloadDiarizationModels() {
        guard !isDownloadingDiarization else { return }
        isDownloadingDiarization = true
        Task { [weak self] in
            guard let self else { return }
            do {
                try await speakerKitEngine.downloadModels()
                modelManager.refreshInstalledState()
            } catch {
                self.hudErrorMessage = "Diarization download failed: \(error.localizedDescription)"
            }
            self.isDownloadingDiarization = false
        }
    }

    public func copyPlainText() {
        guard let text = currentRewindResult?.plainText, !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showToast("Copied transcript text")
    }

    public func copyMarkdown() {
        guard let md = currentRewindResult?.markdownText, !md.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(md, forType: .string)
        showToast("Copied Markdown transcript")
    }

    public func exportCurrentClipWAV() {
        guard let result = currentRewindResult, !result.audioSamples.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.wav]
        let safeName = result.streamName.replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = "EchoSpool-\(safeName)-\(Int(result.lookbackSeconds))s.wav"
        panel.title = "Export Audio Clip (.wav)"

        if panel.runModal() == .OK, let url = panel.url {
            do {
                try WAVExporter.export(samples: result.audioSamples, to: url)
                showToast("Exported \(url.lastPathComponent)")
            } catch {
                hudErrorMessage = "Export failed: \(error.localizedDescription)"
            }
        }
    }

    public func downloadSelectedModel() {
        let preset = settings.selectedModelPreset
        Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await modelManager.download(preset: preset)
                if let streamID = self.selectedStreamID, self.isHUDVisible {
                    self.runRewind(streamID: streamID, lookback: self.selectedLookback)
                }
            } catch {
                self.hudErrorMessage = error.localizedDescription
            }
        }
    }

    public func toggleMicrophoneChannel(_ enabled: Bool) {
        if enabled {
            Task { [weak self] in
                let granted = await PermissionManager.requestMicrophoneIfNeeded()
                await MainActor.run {
                    if granted {
                        self?.settings.micEnabled = true
                    } else {
                        self?.settings.micEnabled = false
                        self?.hudErrorMessage = "Microphone access denied. Enable EchoSpool in System Settings → Privacy & Security → Microphone."
                    }
                }
            }
        } else {
            settings.micEnabled = false
        }
    }

    // MARK: - Private

    private func runRewind(streamID: AudioStreamID, lookback: LookbackPreset) {
        activeRewindTask?.cancel()
        hudErrorMessage = nil

        let clampedLookback = min(lookback.seconds, TimeInterval(settings.bufferDuration.seconds))
        let targetSamples = tapCoordinator.snapshot(streamID: streamID, lastSeconds: clampedLookback)
        let micSamples: [Float]? = (settings.micEnabled && streamID != .microphone)
            ? tapCoordinator.snapshotMicrophone(lastSeconds: clampedLookback)
            : nil

        let streamName = displayedStreams.first(where: { $0.id == streamID })?.name
            ?? (streamID == .globalSystem ? "System Audio" : streamID == .microphone ? "You (Mic)" : "Audio Stream")

        if targetSamples.isEmpty && (micSamples?.isEmpty ?? true) {
            currentRewindResult = RewindResult(
                streamID: streamID,
                streamName: streamName,
                lookbackSeconds: clampedLookback,
                audioSamples: [],
                segments: [],
                noSpeechDetected: true
            )
            isTranscribing = false
            return
        }

        // Show audio waveform immediately while transcription runs
        currentRewindResult = RewindResult(
            streamID: streamID,
            streamName: streamName,
            lookbackSeconds: clampedLookback,
            audioSamples: targetSamples.isEmpty ? (micSamples ?? []) : targetSamples,
            segments: [],
            noSpeechDetected: false
        )

        isTranscribing = true
        liveTranscriptionCoordinator.setSuspendedForUserRewind(true)
        let language = settings.languageOverride
        let diarizationEnabled = settings.diarizationEnabled
        let cacheSlice: RollingTranscriptSlice? = diarizationEnabled
            ? nil
            : rollingCache.slice(for: streamID, lastSeconds: clampedLookback)

        activeRewindTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.liveTranscriptionCoordinator.setSuspendedForUserRewind(false)
            }
            do {
                let result = try await self.rewindPipeline.process(
                    streamID: streamID,
                    streamName: streamName,
                    lookbackSeconds: clampedLookback,
                    targetSamples: targetSamples,
                    micSamples: micSamples,
                    language: language,
                    diarizationEnabled: diarizationEnabled,
                    rollingCacheSlice: cacheSlice
                )
                if !Task.isCancelled {
                    self.currentRewindResult = result
                    self.isTranscribing = false
                    if self.settings.autoRecapOnRewind,
                       self.settings.recapProvider != .disabled,
                       !result.segments.isEmpty
                    {
                        self.generateQuickRecap()
                    }
                }
            } catch {
                if !Task.isCancelled {
                    self.currentRewindResult = RewindResult(
                        streamID: streamID,
                        streamName: streamName,
                        lookbackSeconds: clampedLookback,
                        audioSamples: targetSamples,
                        segments: [],
                        noSpeechDetected: false
                    )
                    self.hudErrorMessage = error.localizedDescription
                    self.isTranscribing = false
                }
            }
        }
    }

    private func clampLookbackToBuffer() {
        let maxSec = settings.bufferDuration.seconds
        if selectedLookback.rawValue > maxSec {
            selectedLookback = LookbackPreset.allCases.last(where: { $0.rawValue <= maxSec }) ?? .fifteenSeconds
        }
    }

    private func registerHotkey() {
        hotkeyManager.register(keyCode: settings.hotkeyKeyCode, modifiers: settings.hotkeyModifiers) { [weak self] in
            Task { @MainActor in
                self?.triggerRewind()
            }
        }
    }

    private func bindUpdates() {
        tapCoordinator.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        modelManager.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        settings.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        settings.$selectedModelPreset
            .dropFirst()
            .sink { [weak self] _ in
                self?.rollingCache.wipeAll()
                Task { await self?.whisperEngine.unload() }
            }
            .store(in: &cancellables)

        settings.$bufferDuration
            .dropFirst()
            .sink { [weak self] _ in
                self?.clampLookbackToBuffer()
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(settings.$hotkeyKeyCode, settings.$hotkeyModifiers)
            .dropFirst()
            .sink { [weak self] _, _ in
                self?.registerHotkey()
            }
            .store(in: &cancellables)
    }

    private func showToast(_ text: String) {
        toastMessage = text
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if self?.toastMessage == text {
                self?.toastMessage = nil
            }
        }
    }
}
