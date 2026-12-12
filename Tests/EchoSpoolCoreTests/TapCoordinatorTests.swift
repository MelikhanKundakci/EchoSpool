import XCTest
@testable import EchoSpoolCore

final class TapCoordinatorTests: XCTestCase {
    private func makeProcesses() -> [DiscoveredAudioProcess] {
        [
            DiscoveredAudioProcess(processObjectID: 101, pid: 1001, bundleID: "com.hnc.Discord", name: "Discord", isRunningOutput: true),
            DiscoveredAudioProcess(processObjectID: 102, pid: 1002, bundleID: "com.apple.Safari", name: "Safari", isRunningOutput: true),
            DiscoveredAudioProcess(processObjectID: 103, pid: 1003, bundleID: "com.spotify.client", name: "Spotify", isRunningOutput: true),
            DiscoveredAudioProcess(processObjectID: 104, pid: 1004, bundleID: "us.zoom.xos", name: "zoom.us", isRunningOutput: false),
            DiscoveredAudioProcess(processObjectID: 105, pid: 1005, bundleID: "com.google.Chrome", name: "Google Chrome", isRunningOutput: true),
            DiscoveredAudioProcess(processObjectID: 106, pid: 1006, bundleID: "systemsoundserverd", name: "systemsoundserverd", isRunningOutput: true),
            DiscoveredAudioProcess(processObjectID: 107, pid: 1007, bundleID: "com.apple.PowerChime", name: "PowerChime", isRunningOutput: true),
            DiscoveredAudioProcess(processObjectID: 108, pid: 1008, bundleID: "com.apple.mail", name: "Mail", isRunningOutput: true),
        ]
    }

    func testSystemAudioFilterBlocksDaemonsAndKeepsUserApps() {
        XCTAssertTrue(SystemAudioFilter.isSystemSoundOrDaemon(bundleID: "systemsoundserverd", processName: nil))
        XCTAssertTrue(SystemAudioFilter.isSystemSoundOrDaemon(bundleID: "com.apple.PowerChime", processName: "PowerChime"))
        XCTAssertTrue(SystemAudioFilter.isSystemSoundOrDaemon(bundleID: "com.apple.notificationcenterui", processName: nil))
        XCTAssertTrue(SystemAudioFilter.isSystemSoundOrDaemon(bundleID: "com.apple.mail", processName: "Mail"))
        XCTAssertTrue(SystemAudioFilter.isSystemSoundOrDaemon(bundleID: "pid.999", processName: nil))

        XCTAssertFalse(SystemAudioFilter.isSystemSoundOrDaemon(bundleID: "com.apple.Safari", processName: "Safari"))
        XCTAssertFalse(SystemAudioFilter.isSystemSoundOrDaemon(bundleID: "com.microsoft.teams2", processName: "Microsoft Teams"))
        XCTAssertFalse(SystemAudioFilter.isSystemSoundOrDaemon(bundleID: "com.hnc.Discord", processName: "Discord"))
    }

    func testCanonicalGroupingCollapsesHelperProcesses() {
        let safariWebKit = SystemAudioFilter.canonicalAppIdentity(
            bundleID: "com.apple.WebKit.GPU",
            name: "Safari Graphics and Media",
            runningApps: []
        )
        XCTAssertEqual(safariWebKit.bundleID, "com.apple.Safari")

        let discordHelper = SystemAudioFilter.canonicalAppIdentity(
            bundleID: "com.hnc.Discord.helper.Renderer",
            name: "Discord Helper (Renderer)",
            runningApps: []
        )
        XCTAssertEqual(discordHelper.bundleID, "com.hnc.Discord")

        let procs = [
            DiscoveredAudioProcess(processObjectID: 201, pid: 2001, bundleID: "com.microsoft.teams2", name: "Microsoft Teams", isRunningOutput: false),
            DiscoveredAudioProcess(processObjectID: 202, pid: 2002, bundleID: "com.microsoft.teams2", name: "Microsoft Teams", isRunningOutput: true),
        ]
        let grouped = TapSelectionPlanner.groupProcesses(procs)
        XCTAssertEqual(grouped.count, 1)
        XCTAssertEqual(grouped[0].processObjectIDs, [201, 202])
        XCTAssertTrue(grouped[0].isRunningOutput)
    }

    func testAutoPerAppRespectsIgnoreListSystemSoundsAndConcurrencyCap() {
        let processes = makeProcesses()
        let plan = TapSelectionPlanner.plan(
            discovered: processes,
            existingKeys: [.app(bundleID: "us.zoom.xos", pid: 0)],
            lastActiveByKey: [:],
            mode: .autoPerApp,
            ignoredBundleIDs: Set(SettingsStore.defaultIgnoredBundleIDs),
            pinnedBundleIDs: [],
            maxConcurrentApps: 3,
            ignoreSystemSounds: true
        )

        XCTAssertFalse(plan.usesGlobalTap)
        let bundleIDs = Set(plan.perAppTargets.map(\.bundleID))
        XCTAssertEqual(bundleIDs, ["com.hnc.Discord", "com.apple.Safari", "com.google.Chrome"])
        XCTAssertFalse(bundleIDs.contains("com.spotify.client"))
        XCTAssertFalse(bundleIDs.contains("systemsoundserverd"))
        XCTAssertFalse(bundleIDs.contains("com.apple.PowerChime"))
    }

    func testAutoPerAppKeepsExistingInactiveAppWhenUnderCap() {
        let processes = makeProcesses()
        let plan = TapSelectionPlanner.plan(
            discovered: processes,
            existingKeys: [.app(bundleID: "us.zoom.xos", pid: 0)],
            lastActiveByKey: [.app(bundleID: "us.zoom.xos", pid: 0): Date()],
            mode: .autoPerApp,
            ignoredBundleIDs: Set(SettingsStore.defaultIgnoredBundleIDs),
            pinnedBundleIDs: [],
            maxConcurrentApps: 5,
            ignoreSystemSounds: true
        )

        let bundleIDs = Set(plan.perAppTargets.map(\.bundleID))
        XCTAssertTrue(bundleIDs.contains("us.zoom.xos"))
        XCTAssertEqual(bundleIDs.count, 4)
    }

    func testPinnedAppsOnlyMode() {
        let processes = makeProcesses()
        let plan = TapSelectionPlanner.plan(
            discovered: processes,
            existingKeys: [],
            lastActiveByKey: [:],
            mode: .pinnedApps,
            ignoredBundleIDs: Set(SettingsStore.defaultIgnoredBundleIDs),
            pinnedBundleIDs: ["us.zoom.xos", "com.hnc.Discord"],
            maxConcurrentApps: 4,
            ignoreSystemSounds: true
        )

        XCTAssertFalse(plan.usesGlobalTap)
        XCTAssertEqual(Set(plan.perAppTargets.map(\.bundleID)), ["com.hnc.Discord", "us.zoom.xos"])
    }

    func testGlobalMixdownExcludesIgnoredAndSystemSounds() {
        let processes = makeProcesses()
        let plan = TapSelectionPlanner.plan(
            discovered: processes,
            existingKeys: [],
            lastActiveByKey: [:],
            mode: .globalMixdown,
            ignoredBundleIDs: Set(SettingsStore.defaultIgnoredBundleIDs),
            pinnedBundleIDs: [],
            maxConcurrentApps: 4,
            ignoreSystemSounds: true
        )

        XCTAssertTrue(plan.usesGlobalTap)
        XCTAssertEqual(Set(plan.globalExcludedObjectIDs), [103, 106, 107, 108])
    }

    @MainActor
    func testSettingsStoreDefaultsAndToggleHelpers() {
        let suiteName = "com.melikhankundakci.echospool.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(userDefaults: defaults)
        XCTAssertEqual(store.captureMode, .autoPerApp)
        XCTAssertEqual(store.bufferDuration, .twoMinutes)
        XCTAssertEqual(store.maxConcurrentApps, 4)
        XCTAssertTrue(store.ignoredBundleIDs.contains("com.spotify.client"))
        XCTAssertTrue(store.ignoreSystemSounds)
        XCTAssertTrue(store.liveBackgroundTranscription)
        XCTAssertTrue(store.autoRecapOnRewind)
        XCTAssertFalse(store.micEnabled)
        XCTAssertEqual(store.selectedModelPreset, .small)
        XCTAssertEqual(store.recapProvider, .fastLocalExtractive)

        store.toggleIgnored(bundleID: "com.apple.Safari")
        XCTAssertTrue(store.ignoredBundleIDs.contains("com.apple.Safari"))
        store.toggleIgnored(bundleID: "com.apple.Safari")
        XCTAssertFalse(store.ignoredBundleIDs.contains("com.apple.Safari"))
    }
}
