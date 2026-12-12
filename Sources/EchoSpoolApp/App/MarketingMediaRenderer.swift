import AppKit
import EchoSpoolCore
import SwiftUI

@MainActor
enum MarketingMediaRenderer {
    static func renderAll(to outputDir: URL) async throws {
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let suite = "com.melikhankundakci.echospool.marketing.\(UUID().uuidString)"
        let state = makeDemoState(suiteName: suite)
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }

        // 1. screenshot-hud.png
        configureTeamsScenario(state, includeRecap: true, lookback: .twoMinutes, toast: nil)
        try saveSwiftUIView(
            desktopCanvas(width: 1120, height: 720) {
                macWindowChrome(title: "EchoSpool Rewind") {
                    RewindHUDView(appState: state, useSnapshotBackground: true)
                        .frame(width: 720, height: 520)
                }
            },
            to: outputDir.appendingPathComponent("screenshot-hud.png"),
            width: 1120,
            height: 720
        )

        // 2. screenshot-menubar.png
        try saveSwiftUIView(
            desktopCanvas(width: 960, height: 660) {
                VStack(spacing: 10) {
                    menuBarStrip(active: true)
                    HStack {
                        Spacer()
                        MenuBarPopoverView(appState: state, useSnapshotRendering: true)
                            .background(Color(red: 0.10, green: 0.13, blue: 0.20))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                            )
                            .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
                    }
                    .padding(.trailing, 32)
                    Spacer()
                }
                .padding(.top, 20)
            },
            to: outputDir.appendingPathComponent("screenshot-menubar.png"),
            width: 960,
            height: 660
        )

        // 3. screenshot-diarization.png
        configureDiarizationScenario(state)
        try saveSwiftUIView(
            desktopCanvas(width: 1120, height: 760) {
                macWindowChrome(title: "EchoSpool Rewind") {
                    RewindHUDView(appState: state, useSnapshotBackground: true)
                        .frame(width: 720, height: 600)
                }
            },
            to: outputDir.appendingPathComponent("screenshot-diarization.png"),
            width: 1120,
            height: 760
        )

        // 4. screenshot-settings.png
        try saveSwiftUIView(
            desktopCanvas(width: 1080, height: 740) {
                macWindowChrome(title: "EchoSpool Settings & Models") {
                    ModelManagerView(appState: state, useSnapshotRendering: true)
                        .frame(width: 650, height: 590)
                        .background(Color(red: 0.11, green: 0.13, blue: 0.18))
                }
            },
            to: outputDir.appendingPathComponent("screenshot-settings.png"),
            width: 1080,
            height: 740
        )

        // 5. Real animated Demo GIF & MP4 rendered from actual SwiftUI frames
        try renderDemoMedia(state: state, outputDir: outputDir)
    }

    // MARK: - Demo Fixtures

    private static func makeDemoState(suiteName: String) -> AppState {
        let state = AppState(forMarketingPreviewWithDefaults: suiteName)
        state.settings.hasCompletedOnboarding = true
        state.settings.micEnabled = true
        state.settings.diarizationEnabled = true
        state.settings.bufferDuration = .twoMinutes
        state.settings.recapProvider = .fastLocalExtractive
        state.settings.autoRecapOnRewind = true
        state.previewModelInstalledOverride = true

        let teamsID = AudioStreamID.app(bundleID: "com.microsoft.teams2", pid: 0)
        let safariID = AudioStreamID.app(bundleID: "com.apple.Safari", pid: 0)

        let teamsIcon = symbolBadgePNG(symbolName: "video.fill", bgColor: NSColor(calibratedRed: 0.34, green: 0.36, blue: 0.85, alpha: 1))
        let safariIcon = symbolBadgePNG(symbolName: "safari.fill", bgColor: NSColor(calibratedRed: 0.12, green: 0.56, blue: 0.94, alpha: 1))

        state.previewStreamsOverride = [
            AudioStreamInfo(
                id: teamsID,
                name: "Microsoft Teams",
                bundleID: "com.microsoft.teams2",
                pid: 4120,
                iconPNGData: teamsIcon,
                isRunningOutput: true,
                isMutedOrIgnored: false,
                rmsLevel: 0.14,
                isSpeechActive: true,
                filledSeconds: 120,
                maxSeconds: 120,
                ramBytes: 7_680_000,
                silentZeroWarning: false
            ),
            AudioStreamInfo(
                id: safariID,
                name: "Safari (YouTube)",
                bundleID: "com.apple.Safari",
                pid: 2210,
                iconPNGData: safariIcon,
                isRunningOutput: true,
                isMutedOrIgnored: false,
                rmsLevel: 0.05,
                isSpeechActive: false,
                filledSeconds: 88,
                maxSeconds: 120,
                ramBytes: 7_680_000,
                silentZeroWarning: false
            ),
            AudioStreamInfo(
                id: .microphone,
                name: "You (Mic)",
                bundleID: nil,
                pid: nil,
                iconPNGData: nil,
                isRunningOutput: true,
                isMutedOrIgnored: false,
                rmsLevel: 0.08,
                isSpeechActive: true,
                filledSeconds: 120,
                maxSeconds: 120,
                ramBytes: 7_680_000,
                silentZeroWarning: false
            ),
        ]
        state.previewRAMOverride = "22.0 MB in RAM • 0 B on disk"
        return state
    }

    private static func syntheticSpeechWaveform(seconds: TimeInterval) -> [Float] {
        let count = Int(seconds * 16_000)
        return (0..<count).map { i in
            let t = Double(i) / 16_000.0
            let envelope = 0.25 + 0.55 * abs(sin(t * 2.1) * cos(t * 0.75))
            return Float(sin(t * 440.0 * .pi) * envelope * 0.45)
        }
    }

    private static func configureTeamsScenario(
        _ state: AppState,
        includeRecap: Bool,
        lookback: LookbackPreset,
        toast: String?
    ) {
        let teamsID = AudioStreamID.app(bundleID: "com.microsoft.teams2", pid: 0)
        state.selectedStreamID = teamsID
        state.selectedLookback = lookback
        state.isTranscribing = false
        state.isGeneratingRecap = false
        state.toastMessage = toast

        let segments = [
            TranscriptSegment(
                startTime: 18, endTime: 34, relativeOffsetFromEnd: -102,
                speakerLabel: "Speaker A",
                text: "We finished migrating the Core Audio process taps so Teams stays isolated from browser audio.",
                isLocalUser: false
            ),
            TranscriptSegment(
                startTime: 42, endTime: 58, relativeOffsetFromEnd: -78,
                speakerLabel: "Speaker B",
                text: "Nice — did we also exclude macOS notification chimes like Mail sounds?",
                isLocalUser: false
            ),
            TranscriptSegment(
                startTime: 64, endTime: 78, relativeOffsetFromEnd: -56,
                speakerLabel: "You",
                text: "Yes, systemsoundserverd and PowerChime are filtered out automatically.",
                isLocalUser: true
            ),
            TranscriptSegment(
                startTime: 96, endTime: 116, relativeOffsetFromEnd: -24,
                speakerLabel: "Speaker A",
                text: "Hey, can you confirm if the zero-fill RAM wipe tests passed before we tag v0.2?",
                isLocalUser: false
            ),
        ]

        let recap = includeRecap
            ? "Recent topic: Core Audio process taps & system chime filtering are done. • Question asked: Can you confirm if the zero-fill RAM wipe tests passed before tagging v0.2?"
            : nil

        state.currentRewindResult = RewindResult(
            streamID: teamsID,
            streamName: "Microsoft Teams",
            lookbackSeconds: lookback.seconds,
            audioSamples: syntheticSpeechWaveform(seconds: lookback.seconds),
            detectedLanguage: "en",
            segments: segments,
            noSpeechDetected: false,
            recapText: recap
        )
    }

    private static func configureSafariScenario(_ state: AppState, lookback: LookbackPreset, toast: String? = nil) {
        let safariID = AudioStreamID.app(bundleID: "com.apple.Safari", pid: 0)
        state.selectedStreamID = safariID
        state.selectedLookback = lookback
        state.isTranscribing = false
        state.isGeneratingRecap = false
        state.toastMessage = toast

        let segments = [
            TranscriptSegment(
                startTime: 4, endTime: 14, relativeOffsetFromEnd: -26,
                speakerLabel: "Speaker A",
                text: "With Core Audio Process Taps on macOS 14.2, you don't need BlackHole or virtual kernel drivers.",
                isLocalUser: false
            ),
            TranscriptSegment(
                startTime: 16, endTime: 28, relativeOffsetFromEnd: -14,
                speakerLabel: "Speaker A",
                text: "Every application exposes its own audio stream directly to WhisperKit on the Neural Engine.",
                isLocalUser: false
            ),
        ]

        state.currentRewindResult = RewindResult(
            streamID: safariID,
            streamName: "Safari (YouTube)",
            lookbackSeconds: lookback.seconds,
            audioSamples: syntheticSpeechWaveform(seconds: lookback.seconds),
            detectedLanguage: "en",
            segments: segments,
            noSpeechDetected: false,
            recapText: "Core Audio Process Taps capture per-app streams natively on macOS 14.2+ without virtual audio drivers."
        )
    }

    private static func configureDiarizationScenario(_ state: AppState) {
        let teamsID = AudioStreamID.app(bundleID: "com.microsoft.teams2", pid: 0)
        state.selectedStreamID = teamsID
        state.selectedLookback = .twoMinutes
        state.isTranscribing = false
        state.isGeneratingRecap = false
        state.toastMessage = nil

        let segments = [
            TranscriptSegment(
                startTime: 12, endTime: 25, relativeOffsetFromEnd: -108,
                speakerLabel: "Speaker A",
                text: "Let's review the latency numbers for the 2-minute Teams rewind window.",
                isLocalUser: false
            ),
            TranscriptSegment(
                startTime: 26, endTime: 40, relativeOffsetFromEnd: -94,
                speakerLabel: "Speaker B",
                text: "With live background chunking, the first 108 seconds come straight from RAM in zero milliseconds.",
                isLocalUser: false
            ),
            TranscriptSegment(
                startTime: 44, endTime: 60, relativeOffsetFromEnd: -76,
                speakerLabel: "You",
                text: "Right, and word-level SpeakerKit alignment keeps Speaker A and Speaker B cleanly split.",
                isLocalUser: true
            ),
            TranscriptSegment(
                startTime: 68, endTime: 86, relativeOffsetFromEnd: -52,
                speakerLabel: "Speaker A",
                text: "What about German calls? Does WhisperKit auto-detect DE and EN in the same workflow?",
                isLocalUser: false
            ),
            TranscriptSegment(
                startTime: 89, endTime: 108, relativeOffsetFromEnd: -31,
                speakerLabel: "You",
                text: "Yes, auto-detect handles German and English seamlessly, or you can lock a language in Settings.",
                isLocalUser: true
            ),
        ]

        state.currentRewindResult = RewindResult(
            streamID: teamsID,
            streamName: "Microsoft Teams",
            lookbackSeconds: 120,
            audioSamples: syntheticSpeechWaveform(seconds: 120),
            detectedLanguage: "en",
            segments: segments,
            noSpeechDetected: false,
            recapText: "Recent topic: Live chunking + word-level SpeakerKit alignment make 2m rewinds instant. • Question asked: Does WhisperKit auto-detect DE and EN?"
        )
    }

    // MARK: - Demo Animation Frames

    private static func renderDemoMedia(state: AppState, outputDir: URL) throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("echospool_demo_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        var framePaths: [String] = []
        func emitFrame<V: View>(_ view: V, repeatCount: Int) throws {
            let idx = framePaths.count
            let url = tmpDir.appendingPathComponent(String(format: "frame_%03d.png", idx))
            try saveSwiftUIView(view, to: url, width: 1120, height: 720)
            for _ in 0..<repeatCount {
                let copyIdx = framePaths.count
                if copyIdx == idx {
                    framePaths.append(url.path)
                } else {
                    let copyURL = tmpDir.appendingPathComponent(String(format: "frame_%03d.png", copyIdx))
                    try FileManager.default.copyItem(at: url, to: copyURL)
                    framePaths.append(copyURL.path)
                }
            }
        }

        // Frame 1: Menu bar popover live buffering (1.5s -> 3 frames @ 2fps)
        try emitFrame(
            desktopCanvas(width: 1120, height: 720) {
                VStack(spacing: 10) {
                    menuBarStrip(active: true)
                    HStack {
                        Spacer()
                        MenuBarPopoverView(appState: state, useSnapshotRendering: true)
                            .background(Color(red: 0.10, green: 0.13, blue: 0.20))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                            )
                            .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
                    }
                    .padding(.trailing, 32)
                    Spacer()
                }
                .padding(.top, 20)
            },
            repeatCount: 3
        )

        // Frame 2: Hotkey ⌘⇧R pressed (1.0s -> 2 frames)
        try emitFrame(
            desktopCanvas(width: 1120, height: 720) {
                VStack(spacing: 14) {
                    Image(systemName: "command")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(.teal)
                    Text("⌘ ⇧ R")
                        .font(.system(size: 38, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                    Text("Instant Rewind — Microsoft Teams (Last 2m)")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white.opacity(0.8))
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 28)
                .background(Color(red: 0.08, green: 0.11, blue: 0.18).opacity(0.95), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Color.teal.opacity(0.45), lineWidth: 1.5)
                )
            },
            repeatCount: 2
        )

        // Frame 3: Rewind Window opens with Teams transcript (1.5s -> 3 frames)
        configureTeamsScenario(state, includeRecap: false, lookback: .twoMinutes, toast: nil)
        try emitFrame(
            desktopCanvas(width: 1120, height: 720) {
                macWindowChrome(title: "EchoSpool Rewind") {
                    RewindHUDView(appState: state, useSnapshotBackground: true)
                        .frame(width: 720, height: 520)
                }
            },
            repeatCount: 3
        )

        // Frame 4: Auto Catch-Up Recap appears (2.0s -> 4 frames)
        configureTeamsScenario(state, includeRecap: true, lookback: .twoMinutes, toast: nil)
        try emitFrame(
            desktopCanvas(width: 1120, height: 720) {
                macWindowChrome(title: "EchoSpool Rewind") {
                    RewindHUDView(appState: state, useSnapshotBackground: true)
                        .frame(width: 720, height: 520)
                }
            },
            repeatCount: 4
        )

        // Frame 5: Switch to Safari tab (30s lookback) (1.5s -> 3 frames)
        configureSafariScenario(state, lookback: .thirtySeconds, toast: nil)
        try emitFrame(
            desktopCanvas(width: 1120, height: 720) {
                macWindowChrome(title: "EchoSpool Rewind") {
                    RewindHUDView(appState: state, useSnapshotBackground: true)
                        .frame(width: 720, height: 520)
                }
            },
            repeatCount: 3
        )

        // Frame 6: Copy Markdown toast (1.5s -> 3 frames)
        configureTeamsScenario(state, includeRecap: true, lookback: .twoMinutes, toast: "Copied Markdown transcript")
        try emitFrame(
            desktopCanvas(width: 1120, height: 720) {
                macWindowChrome(title: "EchoSpool Rewind") {
                    RewindHUDView(appState: state, useSnapshotBackground: true)
                        .frame(width: 720, height: 520)
                }
            },
            repeatCount: 3
        )

        let ffmpegPath = "/opt/homebrew/bin/ffmpeg"
        guard FileManager.default.fileExists(atPath: ffmpegPath) else { return }

        let gifURL = outputDir.appendingPathComponent("demo.gif")
        let mp4URL = outputDir.appendingPathComponent("demo.mp4")

        try runFFmpeg(
            ffmpegPath: ffmpegPath,
            args: [
                "-nostdin", "-loglevel", "error", "-y",
                "-framerate", "2",
                "-i", tmpDir.appendingPathComponent("frame_%03d.png").path,
                "-vf", "scale=960:-1:flags=lanczos,split[s0][s1];[s0]palettegen=max_colors=192[p];[s1][p]paletteuse=dither=sierra2_4a",
                "-loop", "0",
                gifURL.path,
            ]
        )

        try runFFmpeg(
            ffmpegPath: ffmpegPath,
            args: [
                "-nostdin", "-loglevel", "error", "-y",
                "-framerate", "2",
                "-i", tmpDir.appendingPathComponent("frame_%03d.png").path,
                "-vf", "fps=30,scale=1120:-2:flags=lanczos",
                "-c:v", "libx264", "-preset", "slow", "-crf", "20", "-pix_fmt", "yuv420p",
                "-movflags", "+faststart",
                "-an",
                mp4URL.path,
            ]
        )
    }

    private static func runFFmpeg(ffmpegPath: String, args: [String]) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffmpegPath)
        proc.standardInput = FileHandle.nullDevice
        proc.arguments = args
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            throw NSError(domain: "MarketingMediaRenderer", code: Int(proc.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "ffmpeg exited with \(proc.terminationStatus)"])
        }
    }

    // MARK: - SwiftUI Canvas Helpers

    @ViewBuilder
    private static func desktopCanvas<Content: View>(
        width: CGFloat,
        height: CGFloat,
        @ViewBuilder content: () -> Content
    ) -> some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.05, green: 0.07, blue: 0.13),
                    Color(red: 0.08, green: 0.12, blue: 0.22),
                    Color(red: 0.05, green: 0.08, blue: 0.16),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Circle()
                .fill(Color.teal.opacity(0.16))
                .frame(width: 420, height: 420)
                .blur(radius: 90)
                .offset(x: -width * 0.25, y: -height * 0.18)

            Circle()
                .fill(Color.indigo.opacity(0.18))
                .frame(width: 460, height: 460)
                .blur(radius: 100)
                .offset(x: width * 0.25, y: height * 0.20)

            content()
        }
        .frame(width: width, height: height)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private static func macWindowChrome<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    Circle().fill(Color(red: 1.0, green: 0.38, blue: 0.35)).frame(width: 12, height: 12)
                    Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 12, height: 12)
                    Circle().fill(Color(red: 0.15, green: 0.80, blue: 0.25)).frame(width: 12, height: 12)
                }
                Spacer()
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                Spacer()
                Color.clear.frame(width: 48, height: 12)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(red: 0.10, green: 0.13, blue: 0.20))

            content()
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.55), radius: 30, y: 16)
    }

    private static func menuBarStrip(active: Bool) -> some View {
        HStack {
            Text("EchoSpool")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
            Spacer()
            HStack(spacing: 12) {
                Image(systemName: active ? "arrow.counterclockwise.circle.fill" : "arrow.counterclockwise.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(.teal)
                Text("Sat 23:30")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 28)
        .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 24)
    }

    private static func saveSwiftUIView<V: View>(
        _ view: V,
        to url: URL,
        width: CGFloat,
        height: CGFloat
    ) throws {
        let renderer = ImageRenderer(content: view.frame(width: width, height: height))
        renderer.scale = 2.0
        guard let cgImage = renderer.cgImage else {
            throw NSError(domain: "MarketingMediaRenderer", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to rasterize SwiftUI view"])
        }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "MarketingMediaRenderer", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
        }
        try data.write(to: url)
    }

    private static func symbolBadgePNG(symbolName: String, bgColor: NSColor) -> Data? {
        let size = NSSize(width: 32, height: 32)
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )
        guard let rep else { return nil }
        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            bgColor.setFill()
            NSBezierPath(roundedRect: NSRect(origin: .zero, size: size), xRadius: 7, yRadius: 7).fill()
            if let sym = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 16, weight: .semibold))
            {
                NSColor.white.set()
                let imgSize = sym.size
                let origin = NSPoint(x: (32 - imgSize.width) / 2, y: (32 - imgSize.height) / 2)
                sym.draw(at: origin, from: .zero, operation: .sourceOver, fraction: 1.0)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
