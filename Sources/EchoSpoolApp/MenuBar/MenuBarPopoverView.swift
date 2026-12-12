import EchoSpoolCore
import SwiftUI

struct MenuBarPopoverView: View {
    @ObservedObject var appState: AppState
    var useSnapshotRendering: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            headerSection

            if !appState.settings.hasCompletedOnboarding {
                onboardingBanner
            }

            if appState.tapCoordinator.hasPermissionWarning {
                permissionBanner
            }

            Divider()

            captureModeBar

            Divider()

            streamsList

            Divider()

            footerActions
        }
        .frame(width: 348)
    }

    private var headerSection: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.counterclockwise.circle.fill")
                .font(.system(size: 20))
                .foregroundStyle(
                    LinearGradient(colors: [.teal, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
                )

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("EchoSpool")
                        .font(.system(size: 13.5, weight: .semibold))
                    statusPill
                }
                Text(appState.formattedRAMFootprint)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var statusPill: some View {
        let isPaused = appState.tapCoordinator.isPaused
        let label = isPaused ? "Paused" : (appState.isTranscribing ? "Transcribing" : "RAM Live")
        let color: Color = isPaused ? .orange : (appState.isTranscribing ? .indigo : .teal)

        return Text(label)
            .font(.system(size: 9.5, weight: .semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }

    private var permissionBanner: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(.orange)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                Text("System Audio Recording permission needed")
                    .font(.system(size: 11.5, weight: .semibold))
                Text("Audio buffers are reading silence. Enable EchoSpool under System Audio Recording Only.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Button("Open System Settings") {
                    PermissionManager.openSystemAudioRecordingSettings()
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .tint(.orange)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12))
    }

    private var onboardingBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "hand.wave.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.teal)
                Text("Welcome to EchoSpool")
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                Button("Got it") {
                    appState.settings.hasCompletedOnboarding = true
                }
                .controlSize(.mini)
                .buttonStyle(.borderless)
            }
            Text("Grant \"System Audio Recording Only\" when prompted (no Screen Recording needed), and download a Whisper model in Settings → Models.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Button("Open Audio Permission") {
                    PermissionManager.openSystemAudioRecordingSettings()
                }
                .controlSize(.mini)
                .buttonStyle(.bordered)
                Button("Download Model") {
                    appState.onOpenSettingsRequested?()
                }
                .controlSize(.mini)
                .buttonStyle(.borderedProminent)
                .tint(.teal)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.teal.opacity(0.10))
    }

    private var captureModeBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                ForEach(CaptureMode.allCases) { mode in
                    let isSelected = appState.settings.captureMode == mode
                    Button {
                        appState.settings.captureMode = mode
                    } label: {
                        Text(mode.shortLabel)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isSelected ? Color.accentColor.opacity(0.24) : Color.clear)
                            )
                            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            Button {
                appState.toggleMicrophoneChannel(!appState.settings.micEnabled)
            } label: {
                Label("Mic", systemImage: appState.settings.micEnabled ? "mic.fill" : "mic.slash")
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(appState.settings.micEnabled ? Color.teal.opacity(0.22) : Color.primary.opacity(0.06))
                    )
                    .foregroundStyle(appState.settings.micEnabled ? Color.teal : Color.secondary)
            }
            .buttonStyle(.plain)
            .help("Toggle separate \"You\" microphone buffer")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var streamsList: some View {
        Group {
            if appState.displayedStreams.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "waveform.path")
                        .font(.system(size: 22))
                        .foregroundStyle(.secondary.opacity(0.7))
                    Text("Waiting for active audio")
                        .font(.system(size: 12.5, weight: .medium))
                    Text("Play audio in Teams, Discord, or Safari, or enable Mic to begin per-app RAM buffering.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 28)
                .frame(maxWidth: .infinity)
            } else if useSnapshotRendering {
                LazyVStack(spacing: 2) {
                    ForEach(appState.displayedStreams) { stream in
                        ActiveAppStreamRow(
                            stream: stream,
                            onRewind: { appState.triggerRewind(for: stream.id) },
                            onIgnoreToggle: stream.bundleID.map { bundleID in
                                { appState.settings.toggleIgnored(bundleID: bundleID) }
                            }
                        )
                    }
                }
                .padding(6)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(appState.displayedStreams) { stream in
                            ActiveAppStreamRow(
                                stream: stream,
                                onRewind: { appState.triggerRewind(for: stream.id) },
                                onIgnoreToggle: stream.bundleID.map { bundleID in
                                    { appState.settings.toggleIgnored(bundleID: bundleID) }
                                }
                            )
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 220)
            }
        }
    }

    private var footerActions: some View {
        VStack(spacing: 8) {
            Button {
                appState.triggerRewind()
            } label: {
                HStack {
                    Image(systemName: "gobackward")
                    Text("Rewind Now")
                        .fontWeight(.semibold)
                    Spacer()
                    Text(appState.hotkeyDisplayString)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)

            HStack(spacing: 6) {
                Button {
                    appState.tapCoordinator.togglePaused()
                } label: {
                    Label(
                        appState.tapCoordinator.isPaused ? "Resume" : "Pause",
                        systemImage: appState.tapCoordinator.isPaused ? "play.fill" : "pause.fill"
                    )
                    .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    appState.tapCoordinator.wipeAllBuffers()
                } label: {
                    Label("Wipe RAM", systemImage: "trash")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button {
                    appState.onOpenSettingsRequested?()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Settings & Models")

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Quit EchoSpool (wipes RAM buffers)")
            }
        }
        .padding(12)
    }
}
