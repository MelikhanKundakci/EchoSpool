import Foundation

public enum CaptureMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case autoPerApp
    case pinnedApps
    case globalMixdown

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .autoPerApp: return "Auto Per-App"
        case .pinnedApps: return "Pinned Apps Only"
        case .globalMixdown: return "Global System Mixdown"
        }
    }

    public var shortLabel: String {
        switch self {
        case .autoPerApp: return "Auto"
        case .pinnedApps: return "Pinned"
        case .globalMixdown: return "System"
        }
    }

    public var descriptionText: String {
        switch self {
        case .autoPerApp:
            return "Automatically isolates each audio-producing app into its own rolling RAM buffer."
        case .pinnedApps:
            return "Buffers only the apps you explicitly pin below."
        case .globalMixdown:
            return "Captures a single system-wide audio mixdown excluding ignored apps."
        }
    }
}

public enum BufferDurationPreset: Int, Codable, CaseIterable, Sendable, Identifiable {
    case thirtySeconds = 30
    case sixtySeconds = 60
    case twoMinutes = 120
    case threeMinutes = 180
    case fiveMinutes = 300
    case tenMinutes = 600

    public var id: Int { rawValue }

    public var seconds: Int { rawValue }

    public var displayName: String {
        switch self {
        case .thirtySeconds: return "30s"
        case .sixtySeconds: return "60s"
        case .twoMinutes: return "2m"
        case .threeMinutes: return "3m"
        case .fiveMinutes: return "5m"
        case .tenMinutes: return "10m"
        }
    }

    public var approximateRAMMegabytesPerStream: Double {
        let bytes = Double(rawValue) * 16_000.0 * Double(MemoryLayout<Float>.size)
        return bytes / (1024.0 * 1024.0)
    }
}

public enum LookbackPreset: Int, Codable, CaseIterable, Sendable, Identifiable {
    case fifteenSeconds = 15
    case thirtySeconds = 30
    case sixtySeconds = 60
    case twoMinutes = 120
    case fiveMinutes = 300

    public var id: Int { rawValue }

    public var seconds: TimeInterval { TimeInterval(rawValue) }

    public var displayName: String {
        switch self {
        case .fifteenSeconds: return "15s"
        case .thirtySeconds: return "30s"
        case .sixtySeconds: return "60s"
        case .twoMinutes: return "2m"
        case .fiveMinutes: return "5m"
        }
    }
}

public enum WhisperModelPreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case tiny
    case base
    case small
    case largeV3Turbo

    public var id: String { rawValue }

    public var variant: String {
        switch self {
        case .tiny: return "openai_whisper-tiny"
        case .base: return "openai_whisper-base"
        case .small: return "openai_whisper-small"
        case .largeV3Turbo: return "openai_whisper-large-v3_turbo"
        }
    }

    public var displayName: String {
        switch self {
        case .tiny: return "Tiny"
        case .base: return "Base"
        case .small: return "Small"
        case .largeV3Turbo: return "Large-v3-Turbo"
        }
    }

    public var badgeSubtitle: String {
        switch self {
        case .tiny: return "Ultra-fast • ~75 MB"
        case .base: return "Fast • ~145 MB"
        case .small: return "Balanced default • ~480 MB"
        case .largeV3Turbo: return "Highest accuracy • ~950 MB"
        }
    }

    public var estimatedSizeMB: Int {
        switch self {
        case .tiny: return 75
        case .base: return 145
        case .small: return 480
        case .largeV3Turbo: return 950
        }
    }
}

public enum RecapProvider: String, Codable, CaseIterable, Sendable, Identifiable {
    case disabled
    case fastLocalExtractive
    case appleIntelligence
    case localOpenAICompatible

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .disabled: return "Off (Transcript Only)"
        case .fastLocalExtractive: return "Instant Local Catch-Up (Zero-Latency)"
        case .appleIntelligence: return "On-Device Apple Intelligence"
        case .localOpenAICompatible: return "Local OpenAI-Compatible Server"
        }
    }
}
