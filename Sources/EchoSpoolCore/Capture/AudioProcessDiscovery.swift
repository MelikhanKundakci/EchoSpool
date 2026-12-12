import AppKit
import CoreAudio
import Foundation

public struct DiscoveredAudioProcess: Identifiable, Hashable, Sendable {
    public var id: AudioObjectID { processObjectID }
    public let processObjectID: AudioObjectID
    public let pid: pid_t
    public let bundleID: String
    public let name: String
    public let isRunningOutput: Bool
    public let iconPNGData: Data?
    public let isSystemSound: Bool

    public init(
        processObjectID: AudioObjectID,
        pid: pid_t,
        bundleID: String,
        name: String,
        isRunningOutput: Bool,
        iconPNGData: Data? = nil,
        isSystemSound: Bool? = nil
    ) {
        self.processObjectID = processObjectID
        self.pid = pid
        self.bundleID = bundleID
        self.name = name
        self.isRunningOutput = isRunningOutput
        self.iconPNGData = iconPNGData
        self.isSystemSound = isSystemSound ?? SystemAudioFilter.isSystemSoundOrDaemon(bundleID: bundleID, processName: name)
    }

    public var streamID: AudioStreamID {
        .app(bundleID: bundleID, pid: 0)
    }
}

public enum SystemAudioFilter {
    private static let exactBlockedBundleIDs: Set<String> = [
        "systemsoundserverd",
        "com.apple.systemsoundserverd",
        "com.apple.powerchime",
        "com.apple.notificationcenterui",
        "com.apple.usernotificationcenter",
        "com.apple.controlcenter",
        "com.apple.siri",
        "com.apple.sirincservice",
        "com.apple.assistantd",
        "com.apple.corespeech",
        "com.apple.sound-settings.extension",
        "com.apple.siri-settings.extension",
        "com.apple.sirisetup.sirisetupsettingsintents",
        "com.apple.audiomxd",
        "com.apple.mediaremoted",
        "com.apple.replayd",
        "com.apple.universalaccessd",
        "com.apple.accessibility.heard",
        "com.apple.accessibilitysettingssearchextension",
        "com.apple.quicklook.quicklookuiservice",
        "com.apple.mediaanalysisd",
        "com.apple.cloudpaird",
        "com.apple.cmio.continuitycaptureagent",
        "com.apple.audio.core-audio-driver-service.helper",
        "com.apple.loginwindow",
        "com.apple.windowserver",
        "com.apple.finder",
        "com.apple.dock",
        "com.apple.mail",
    ]

    public static func isSystemSoundOrDaemon(bundleID: String, processName: String?) -> Bool {
        let lowerID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lowerID.isEmpty || lowerID.hasPrefix("pid.") {
            return true
        }
        if exactBlockedBundleIDs.contains(lowerID) {
            return true
        }
        if let lowerName = processName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            if lowerName == "systemsoundserverd" || lowerName == "powerchime" {
                return true
            }
        }
        // Filter background Apple extensions/daemons except real user-facing browsers/apps like Safari
        if lowerID.hasPrefix("com.apple.") {
            let allowedAppleUserApps: Set<String> = [
                "com.apple.safari",
                "com.apple.facetime",
                "com.apple.music",
                "com.apple.tv",
                "com.apple.quicktimeplayerx",
                "com.apple.podcasts",
                "com.apple.voiceover",
                "com.apple.terminal",
            ]
            if allowedAppleUserApps.contains(lowerID) {
                return false
            }
            if lowerID.hasSuffix(".extension") || lowerID.hasPrefix("com.apple.siri") || lowerID.hasPrefix("com.apple.audio") {
                return true
            }
        }
        return false
    }

    public static func canonicalAppIdentity(
        bundleID: String,
        name: String,
        runningApps: [NSRunningApplication] = NSWorkspace.shared.runningApplications
    ) -> (bundleID: String, name: String, iconApp: NSRunningApplication?) {
        let trimmedID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerID = trimmedID.lowercased()

        // WebKit GPU / WebContent helpers owned by Safari
        if (lowerID == "com.apple.webkit.gpu" || lowerID == "com.apple.webkit.webcontent"),
           name.localizedCaseInsensitiveContains("Safari")
        {
            let safariApp = runningApps.first { $0.bundleIdentifier?.lowercased() == "com.apple.safari" }
            return ("com.apple.Safari", safariApp?.localizedName ?? "Safari", safariApp)
        }

        // Collapse "<parent>.helper..." / "<parent>.renderer..." under parent bundle ID
        let suffixes = [".helper.renderer", ".helper.gpu", ".helper.plugin", ".helper", ".renderer", ".gpu"]
        for suffix in suffixes {
            if let range = lowerID.range(of: suffix) {
                let parentPrefix = String(trimmedID[..<range.lowerBound])
                if let parentApp = runningApps.first(where: {
                    $0.bundleIdentifier?.caseInsensitiveCompare(parentPrefix) == .orderedSame
                }) {
                    return (
                        parentApp.bundleIdentifier ?? parentPrefix,
                        parentApp.localizedName ?? name,
                        parentApp
                    )
                }
                let fallbackName = parentPrefix.components(separatedBy: ".").last ?? name
                return (parentPrefix, fallbackName, nil)
            }
        }

        let matchedApp = runningApps.first {
            $0.bundleIdentifier?.caseInsensitiveCompare(trimmedID) == .orderedSame
        }
        return (trimmedID, matchedApp?.localizedName ?? name, matchedApp)
    }
}

/// Discovers running audio processes via Core Audio HAL (`kAudioHardwarePropertyProcessObjectList`)
/// and enriches them with `NSRunningApplication` metadata (name, icon) and parent-app grouping.
public final class AudioProcessDiscovery: @unchecked Sendable {
    public var onProcessesChanged: (@Sendable ([DiscoveredAudioProcess]) -> Void)?
    public var onDefaultOutputDeviceChanged: (@Sendable () -> Void)?

    private let queue = DispatchQueue(label: "com.melikhankundakci.echospool.processDiscovery")
    private var pollTimer: DispatchSourceTimer?
    private var processListListenerBlock: AudioObjectPropertyListenerBlock?
    private var defaultDeviceListenerBlock: AudioObjectPropertyListenerBlock?
    private var iconCache: [String: Data] = [:]
    private let selfPID = ProcessInfo.processInfo.processIdentifier

    public init() {}

    deinit {
        stopMonitoring()
    }

    public func startMonitoring() {
        queue.async { [weak self] in
            self?.installHALListenersLocked()
            self?.startPollTimerLocked()
            self?.emitCurrentProcessesLocked()
        }
    }

    public func stopMonitoring() {
        queue.sync {
            pollTimer?.cancel()
            pollTimer = nil

            let sysObj = AudioObjectID(kAudioObjectSystemObject)
            if let block = processListListenerBlock {
                var addr = AudioObjectPropertyAddress(
                    mSelector: kAudioHardwarePropertyProcessObjectList,
                    mScope: kAudioObjectPropertyScopeGlobal,
                    mElement: kAudioObjectPropertyElementMain
                )
                AudioObjectRemovePropertyListenerBlock(sysObj, &addr, queue, block)
                processListListenerBlock = nil
            }
            if let block = defaultDeviceListenerBlock {
                var addr = AudioObjectPropertyAddress(
                    mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                    mScope: kAudioObjectPropertyScopeGlobal,
                    mElement: kAudioObjectPropertyElementMain
                )
                AudioObjectRemovePropertyListenerBlock(sysObj, &addr, queue, block)
                defaultDeviceListenerBlock = nil
            }
        }
    }

    public func snapshotProcesses() -> [DiscoveredAudioProcess] {
        queue.sync {
            fetchProcessesLocked()
        }
    }

    public static func defaultOutputDeviceUID() -> String? {
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceID)
        guard status == noErr, deviceID != AudioObjectID(kAudioObjectUnknown) else { return nil }

        var uid: CFString = "" as CFString
        var uidSize = UInt32(MemoryLayout<CFString>.size)
        var uidAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let uidStatus = withUnsafeMutablePointer(to: &uid) { ptr in
            AudioObjectGetPropertyData(deviceID, &uidAddr, 0, nil, &uidSize, ptr)
        }
        return uidStatus == noErr ? (uid as String) : nil
    }

    // MARK: - Private

    private func installHALListenersLocked() {
        let sysObj = AudioObjectID(kAudioObjectSystemObject)

        if processListListenerBlock == nil {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyProcessObjectList,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                self?.emitCurrentProcessesLocked()
            }
            if AudioObjectAddPropertyListenerBlock(sysObj, &addr, queue, block) == noErr {
                processListListenerBlock = block
            }
        }

        if defaultDeviceListenerBlock == nil {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                self?.onDefaultOutputDeviceChanged?()
            }
            if AudioObjectAddPropertyListenerBlock(sysObj, &addr, queue, block) == noErr {
                defaultDeviceListenerBlock = block
            }
        }
    }

    private func startPollTimerLocked() {
        guard pollTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1.5, repeating: 1.5)
        timer.setEventHandler { [weak self] in
            self?.emitCurrentProcessesLocked()
        }
        timer.resume()
        pollTimer = timer
    }

    private func emitCurrentProcessesLocked() {
        let list = fetchProcessesLocked()
        onProcessesChanged?(list)
    }

    private func fetchProcessesLocked() -> [DiscoveredAudioProcess] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr,
              size >= UInt32(MemoryLayout<AudioObjectID>.size)
        else {
            return []
        }

        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var objectIDs = [AudioObjectID](repeating: 0, count: count)
        let status = objectIDs.withUnsafeMutableBufferPointer { buf in
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, buf.baseAddress!)
        }
        guard status == noErr else { return [] }

        let allRunningApps = NSWorkspace.shared.runningApplications
        var results: [DiscoveredAudioProcess] = []
        results.reserveCapacity(objectIDs.count)

        for objID in objectIDs {
            guard let pid = readPID(objID), pid > 0, pid != selfPID else { continue }
            let isRunning = readIsRunningOutput(objID)
            let halBundleID = readBundleID(objID)
            let runningApp = allRunningApps.first(where: { $0.processIdentifier == pid }) ?? NSRunningApplication(processIdentifier: pid)

            let rawBundleID = (halBundleID?.isEmpty == false ? halBundleID : nil)
                ?? runningApp?.bundleIdentifier
                ?? "pid.\(pid)"
            if rawBundleID == Bundle.main.bundleIdentifier { continue }

            let rawName = runningApp?.localizedName
                ?? (rawBundleID.hasPrefix("pid.") ? "" : (rawBundleID.components(separatedBy: ".").last ?? ""))

            let canonical = SystemAudioFilter.canonicalAppIdentity(
                bundleID: rawBundleID,
                name: rawName,
                runningApps: allRunningApps
            )
            let isSystem = SystemAudioFilter.isSystemSoundOrDaemon(bundleID: canonical.bundleID, processName: canonical.name)
                || (runningApp == nil && canonical.iconApp == nil && rawBundleID.hasPrefix("pid."))

            let iconData = cachedIconPNG(for: canonical.bundleID, app: canonical.iconApp ?? runningApp)
            results.append(
                DiscoveredAudioProcess(
                    processObjectID: objID,
                    pid: pid,
                    bundleID: canonical.bundleID,
                    name: canonical.name.isEmpty ? canonical.bundleID : canonical.name,
                    isRunningOutput: isRunning,
                    iconPNGData: iconData,
                    isSystemSound: isSystem
                )
            )
        }

        return results
    }

    private func readPID(_ objectID: AudioObjectID) -> pid_t? {
        var pid: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(objectID, &addr, 0, nil, &size, &pid)
        return status == noErr ? pid : nil
    }

    private func readIsRunningOutput(_ objectID: AudioObjectID) -> Bool {
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunningOutput,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(objectID, &addr, 0, nil, &size, &running)
        return status == noErr && running != 0
    }

    private func readBundleID(_ objectID: AudioObjectID) -> String? {
        var bundleRef: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = withUnsafeMutablePointer(to: &bundleRef) { ptr in
            AudioObjectGetPropertyData(objectID, &addr, 0, nil, &size, ptr)
        }
        return status == noErr ? (bundleRef as String) : nil
    }

    private func cachedIconPNG(for bundleID: String, app: NSRunningApplication?) -> Data? {
        if let existing = iconCache[bundleID] {
            return existing
        }
        guard let icon = app?.icon else { return nil }
        let targetSize = NSSize(width: 32, height: 32)
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 32,
            pixelsHigh: 32,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
        guard let rep else { return nil }
        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            icon.draw(in: NSRect(origin: .zero, size: targetSize), from: .zero, operation: .copy, fraction: 1.0)
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.representation(using: .png, properties: [:]) else { return nil }
        iconCache[bundleID] = data
        return data
    }
}
