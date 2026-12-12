import Foundation

public enum AudioStreamID: Hashable, Codable, Sendable {
    case app(bundleID: String, pid: pid_t)
    case globalSystem
    case microphone

    public var stableKey: String {
        switch self {
        case .app(let bundleID, let pid):
            return "app:\(bundleID):\(pid)"
        case .globalSystem:
            return "global"
        case .microphone:
            return "mic"
        }
    }

    public var bundleIdentifier: String? {
        switch self {
        case .app(let bundleID, _): return bundleID
        case .globalSystem, .microphone: return nil
        }
    }
}

public struct AudioStreamInfo: Identifiable, Hashable, Sendable {
    public let id: AudioStreamID
    public let name: String
    public let bundleID: String?
    public let pid: pid_t?
    public let iconPNGData: Data?
    public let isRunningOutput: Bool
    public let isMutedOrIgnored: Bool
    public let rmsLevel: Float
    public let isSpeechActive: Bool
    public let filledSeconds: TimeInterval
    public let maxSeconds: TimeInterval
    public let ramBytes: Int
    public let silentZeroWarning: Bool
    public let lastActiveDate: Date

    public init(
        id: AudioStreamID,
        name: String,
        bundleID: String?,
        pid: pid_t?,
        iconPNGData: Data?,
        isRunningOutput: Bool,
        isMutedOrIgnored: Bool,
        rmsLevel: Float,
        isSpeechActive: Bool,
        filledSeconds: TimeInterval,
        maxSeconds: TimeInterval,
        ramBytes: Int,
        silentZeroWarning: Bool,
        lastActiveDate: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.bundleID = bundleID
        self.pid = pid
        self.iconPNGData = iconPNGData
        self.isRunningOutput = isRunningOutput
        self.isMutedOrIgnored = isMutedOrIgnored
        self.rmsLevel = rmsLevel
        self.isSpeechActive = isSpeechActive
        self.filledSeconds = filledSeconds
        self.maxSeconds = maxSeconds
        self.ramBytes = ramBytes
        self.silentZeroWarning = silentZeroWarning
        self.lastActiveDate = lastActiveDate
    }

    public var fillProgress: Double {
        guard maxSeconds > 0 else { return 0 }
        return min(1.0, max(0.0, filledSeconds / maxSeconds))
    }
}
