import Combine
import Foundation

public final class SettingsStore: ObservableObject {
    public static let defaultIgnoredBundleIDs: [String] = [
        "com.spotify.client",
        "com.apple.Music",
        "com.tidal.desktop",
        "tv.plex.plexamp",
    ]

    private enum Keys {
        static let captureMode = "echospool.captureMode"
        static let bufferDuration = "echospool.bufferDuration"
        static let maxConcurrentApps = "echospool.maxConcurrentApps"
        static let ignoredBundleIDs = "echospool.ignoredBundleIDs"
        static let pinnedBundleIDs = "echospool.pinnedBundleIDs"
        static let micEnabled = "echospool.micEnabled"
        static let selectedModelPreset = "echospool.selectedModelPreset"
        static let languageOverride = "echospool.languageOverride"
        static let diarizationEnabled = "echospool.diarizationEnabled"
        static let recapProvider = "echospool.recapProvider"
        static let localLLMEndpoint = "echospool.localLLMEndpoint"
        static let localLLMModel = "echospool.localLLMModel"
        static let hotkeyKeyCode = "echospool.hotkeyKeyCode"
        static let hotkeyModifiers = "echospool.hotkeyModifiers"
        static let hasCompletedOnboarding = "echospool.hasCompletedOnboarding"
        static let ignoreSystemSounds = "echospool.ignoreSystemSounds"
        static let liveBackgroundTranscription = "echospool.liveBackgroundTranscription"
        static let autoRecapOnRewind = "echospool.autoRecapOnRewind"
    }

    private let defaults: UserDefaults

    @Published public var captureMode: CaptureMode {
        didSet { defaults.set(captureMode.rawValue, forKey: Keys.captureMode) }
    }

    @Published public var bufferDuration: BufferDurationPreset {
        didSet { defaults.set(bufferDuration.rawValue, forKey: Keys.bufferDuration) }
    }

    @Published public var maxConcurrentApps: Int {
        didSet {
            let clamped = max(1, min(8, maxConcurrentApps))
            if clamped != maxConcurrentApps { maxConcurrentApps = clamped }
            defaults.set(clamped, forKey: Keys.maxConcurrentApps)
        }
    }

    @Published public var ignoredBundleIDs: [String] {
        didSet { defaults.set(ignoredBundleIDs, forKey: Keys.ignoredBundleIDs) }
    }

    @Published public var pinnedBundleIDs: [String] {
        didSet { defaults.set(pinnedBundleIDs, forKey: Keys.pinnedBundleIDs) }
    }

    @Published public var micEnabled: Bool {
        didSet { defaults.set(micEnabled, forKey: Keys.micEnabled) }
    }

    @Published public var selectedModelPreset: WhisperModelPreset {
        didSet { defaults.set(selectedModelPreset.rawValue, forKey: Keys.selectedModelPreset) }
    }

    @Published public var languageOverride: String? {
        didSet {
            if let languageOverride, !languageOverride.isEmpty {
                defaults.set(languageOverride, forKey: Keys.languageOverride)
            } else {
                defaults.removeObject(forKey: Keys.languageOverride)
            }
        }
    }

    @Published public var diarizationEnabled: Bool {
        didSet { defaults.set(diarizationEnabled, forKey: Keys.diarizationEnabled) }
    }

    @Published public var recapProvider: RecapProvider {
        didSet { defaults.set(recapProvider.rawValue, forKey: Keys.recapProvider) }
    }

    @Published public var localLLMEndpoint: String {
        didSet { defaults.set(localLLMEndpoint, forKey: Keys.localLLMEndpoint) }
    }

    @Published public var localLLMModel: String {
        didSet { defaults.set(localLLMModel, forKey: Keys.localLLMModel) }
    }

    /// Carbon virtual key code (default 15 = kVK_ANSI_R).
    @Published public var hotkeyKeyCode: UInt32 {
        didSet { defaults.set(Int(hotkeyKeyCode), forKey: Keys.hotkeyKeyCode) }
    }

    /// Carbon modifier flags (default Cmd + Shift = cmdKey(256) | shiftKey(512) = 768).
    @Published public var hotkeyModifiers: UInt32 {
        didSet { defaults.set(Int(hotkeyModifiers), forKey: Keys.hotkeyModifiers) }
    }

    @Published public var hasCompletedOnboarding: Bool {
        didSet { defaults.set(hasCompletedOnboarding, forKey: Keys.hasCompletedOnboarding) }
    }

    @Published public var ignoreSystemSounds: Bool {
        didSet { defaults.set(ignoreSystemSounds, forKey: Keys.ignoreSystemSounds) }
    }

    @Published public var liveBackgroundTranscription: Bool {
        didSet { defaults.set(liveBackgroundTranscription, forKey: Keys.liveBackgroundTranscription) }
    }

    @Published public var autoRecapOnRewind: Bool {
        didSet { defaults.set(autoRecapOnRewind, forKey: Keys.autoRecapOnRewind) }
    }

    public init(userDefaults: UserDefaults = .standard) {
        self.defaults = userDefaults

        if let raw = userDefaults.string(forKey: Keys.captureMode), let mode = CaptureMode(rawValue: raw) {
            self.captureMode = mode
        } else {
            self.captureMode = .autoPerApp
        }

        let rawDuration = userDefaults.integer(forKey: Keys.bufferDuration)
        self.bufferDuration = BufferDurationPreset(rawValue: rawDuration) ?? .twoMinutes

        let storedMax = userDefaults.integer(forKey: Keys.maxConcurrentApps)
        self.maxConcurrentApps = storedMax > 0 ? max(1, min(8, storedMax)) : 4

        if let ignored = userDefaults.stringArray(forKey: Keys.ignoredBundleIDs) {
            self.ignoredBundleIDs = ignored
        } else {
            self.ignoredBundleIDs = Self.defaultIgnoredBundleIDs
        }

        self.pinnedBundleIDs = userDefaults.stringArray(forKey: Keys.pinnedBundleIDs) ?? [
            "com.hnc.Discord",
            "us.zoom.xos",
            "com.microsoft.teams2",
            "com.tinyspeck.slackmacgap",
        ]

        self.micEnabled = userDefaults.bool(forKey: Keys.micEnabled)

        if let rawPreset = userDefaults.string(forKey: Keys.selectedModelPreset),
           let preset = WhisperModelPreset(rawValue: rawPreset)
        {
            self.selectedModelPreset = preset
        } else {
            self.selectedModelPreset = .small
        }

        self.languageOverride = userDefaults.string(forKey: Keys.languageOverride)
        self.diarizationEnabled = userDefaults.bool(forKey: Keys.diarizationEnabled)

        if let rawRecap = userDefaults.string(forKey: Keys.recapProvider),
           let provider = RecapProvider(rawValue: rawRecap)
        {
            self.recapProvider = provider
        } else {
            self.recapProvider = .fastLocalExtractive
        }

        self.localLLMEndpoint = userDefaults.string(forKey: Keys.localLLMEndpoint) ?? "http://localhost:11434/v1"
        self.localLLMModel = userDefaults.string(forKey: Keys.localLLMModel) ?? "llama3.2"

        if userDefaults.object(forKey: Keys.hotkeyKeyCode) != nil {
            self.hotkeyKeyCode = UInt32(userDefaults.integer(forKey: Keys.hotkeyKeyCode))
        } else {
            self.hotkeyKeyCode = 15 // kVK_ANSI_R
        }

        if userDefaults.object(forKey: Keys.hotkeyModifiers) != nil {
            self.hotkeyModifiers = UInt32(userDefaults.integer(forKey: Keys.hotkeyModifiers))
        } else {
            self.hotkeyModifiers = 768 // cmdKey (256) | shiftKey (512)
        }

        self.hasCompletedOnboarding = userDefaults.bool(forKey: Keys.hasCompletedOnboarding)
        self.ignoreSystemSounds = userDefaults.object(forKey: Keys.ignoreSystemSounds) as? Bool ?? true
        self.liveBackgroundTranscription = userDefaults.object(forKey: Keys.liveBackgroundTranscription) as? Bool ?? true
        self.autoRecapOnRewind = userDefaults.object(forKey: Keys.autoRecapOnRewind) as? Bool ?? true
    }

    public func toggleIgnored(bundleID: String) {
        if let idx = ignoredBundleIDs.firstIndex(of: bundleID) {
            ignoredBundleIDs.remove(at: idx)
        } else {
            ignoredBundleIDs.append(bundleID)
        }
    }

    public func togglePinned(bundleID: String) {
        if let idx = pinnedBundleIDs.firstIndex(of: bundleID) {
            pinnedBundleIDs.remove(at: idx)
        } else {
            pinnedBundleIDs.append(bundleID)
        }
    }
}
