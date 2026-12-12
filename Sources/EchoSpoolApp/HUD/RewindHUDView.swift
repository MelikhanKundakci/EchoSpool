import AppKit
import EchoSpoolCore
import SwiftUI

struct VisualEffectBackground: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

struct RewindHUDView: View {
    @ObservedObject var appState: AppState
    var useSnapshotBackground: Bool = false

    private var isModelInstalled: Bool {
        appState.previewModelInstalledOverride ?? appState.modelManager.installedModels.contains(appState.settings.selectedModelPreset)
    }

    var body: some View {
        ZStack {
            if useSnapshotBackground {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(red: 0.08, green: 0.11, blue: 0.17).opacity(0.96))
            } else {
                VisualEffectBackground(material: .hudWindow, blendingMode: .behindWindow)
            }

            VStack(spacing: 12) {
                streamTabsBar

                lookbackAndSearchBar

                MiniWaveformPlayer(
                    samples: appState.currentRewindResult?.audioSamples ?? [],
                    sampleRate: appState.currentRewindResult?.sampleRate ?? 16_000
                )

                if appState.isGeneratingRecap {
                    recapLoadingBanner
                } else if let recap = appState.currentRewindResult?.recapText, !recap.isEmpty {
                    recapBanner(recap)
                }

                if let warn = appState.currentRewindResult?.diarizationWarning, !warn.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "person.2.slash")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                        Text(warn)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                TranscriptView(
                    result: appState.currentRewindResult,
                    searchQuery: appState.transcriptSearchQuery,
                    isTranscribing: appState.isTranscribing,
                    errorMessage: appState.hudErrorMessage,
                    isSelectedModelInstalled: isModelInstalled,
                    selectedModelName: appState.settings.selectedModelPreset.displayName,
                    downloadProgress: appState.modelManager.downloadProgress[appState.settings.selectedModelPreset],
                    onDownloadModel: { appState.downloadSelectedModel() },
                    useSnapshotRendering: useSnapshotBackground
                )

                actionBar
            }
            .padding(16)

            if let toast = appState.toastMessage {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.ultraThickMaterial, in: Capsule())
                        .shadow(radius: 6)
                        .padding(.bottom, 52)
                }
                .transition(.opacity)
            }
        }
        .frame(minWidth: 580, idealWidth: 720, maxWidth: .infinity, minHeight: 420, idealHeight: 540, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
        )
    }

    private var streamTabsBar: some View {
        HStack(spacing: 8) {
            Group {
                if useSnapshotBackground {
                    streamTabButtons
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        streamTabButtons
                    }
                }
            }

            Spacer(minLength: 4)

            languageMenuBadge

            Button {
                appState.refreshActiveRewind()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Refresh / Rewind latest audio")

            Button {
                appState.isHUDWindowPinnedOnTop.toggle()
            } label: {
                Image(systemName: appState.isHUDWindowPinnedOnTop ? "pin.fill" : "pin")
                    .font(.system(size: 12))
                    .foregroundStyle(appState.isHUDWindowPinnedOnTop ? .teal : .secondary)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(appState.isHUDWindowPinnedOnTop ? "Pinned on top (click to unpin)" : "Pin window on top")

            Button {
                appState.dismissHUD()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Close Rewind Window (Esc / ⌘W)")
        }
    }

    @ViewBuilder
    private var languageMenuBadge: some View {
        let activeBadge: String = {
            if let override = appState.settings.languageOverride, !override.isEmpty {
                return override.uppercased()
            }
            if let detected = appState.currentRewindResult?.detectedLanguage, !detected.isEmpty {
                return "AUTO: \(detected.uppercased())"
            }
            return "AUTO"
        }()

        if useSnapshotBackground {
            Text(activeBadge)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(Color.primary.opacity(0.08), in: Capsule())
                .foregroundStyle(.secondary)
        } else {
            Menu {
                Button("Auto-Detect Language") { appState.setLanguageOverrideAndRewind(nil) }
                Divider()
                Button("English (en)") { appState.setLanguageOverrideAndRewind("en") }
                Button("German / Deutsch (de)") { appState.setLanguageOverrideAndRewind("de") }
                Button("Spanish (es)") { appState.setLanguageOverrideAndRewind("es") }
                Button("French (fr)") { appState.setLanguageOverrideAndRewind("fr") }
                Button("Italian (it)") { appState.setLanguageOverrideAndRewind("it") }
                Button("Turkish (tr)") { appState.setLanguageOverrideAndRewind("tr") }
            } label: {
                Text(activeBadge)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Color.primary.opacity(0.08), in: Capsule())
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Transcription language (click to lock or switch back to Auto)")
        }
    }

    private var streamTabButtons: some View {
        HStack(spacing: 6) {
            if appState.displayedStreams.isEmpty {
                Label("No Active Streams", systemImage: "waveform.slash")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            } else {
                ForEach(appState.displayedStreams) { stream in
                    let isSelected = appState.selectedStreamID == stream.id
                    Button {
                        appState.selectStreamAndRewind(stream.id)
                    } label: {
                        HStack(spacing: 6) {
                            tabIcon(for: stream)
                            Text(stream.name)
                                .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                .lineLimit(1)
                            if stream.isSpeechActive {
                                Circle()
                                    .fill(Color.teal)
                                    .frame(width: 6, height: 6)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.05))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(isSelected ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func tabIcon(for stream: AudioStreamInfo) -> some View {
        if let data = stream.iconPNGData, let img = NSImage(data: data) {
            Image(nsImage: img)
                .resizable()
                .frame(width: 15, height: 15)
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        } else if stream.id == .microphone {
            Image(systemName: "mic.fill")
                .font(.system(size: 11))
                .foregroundStyle(.teal)
        } else {
            Image(systemName: "waveform")
                .font(.system(size: 11))
                .foregroundStyle(.indigo)
        }
    }

    private var lookbackAndSearchBar: some View {
        HStack(spacing: 6) {
            Text("Lookback:")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            let maxSeconds = appState.settings.bufferDuration.seconds
            ForEach(LookbackPreset.allCases) { preset in
                let disabled = preset.rawValue > maxSeconds
                let isSelected = appState.selectedLookback == preset
                Button {
                    appState.selectLookbackAndRewind(preset)
                } label: {
                    Text(preset.displayName)
                        .font(.system(size: 11, weight: isSelected ? .semibold : .medium, design: .monospaced))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(isSelected ? Color.teal.opacity(0.24) : Color.primary.opacity(0.06))
                        )
                        .foregroundStyle(disabled ? Color.secondary.opacity(0.4) : (isSelected ? Color.teal : Color.primary))
                }
                .buttonStyle(.plain)
                .disabled(disabled)
            }

            Spacer()

            if appState.showSearchField {
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("Search transcript…", text: $appState.transcriptSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .frame(width: 145)
                    if !appState.transcriptSearchQuery.isEmpty {
                        Button {
                            appState.transcriptSearchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.06), in: Capsule())
            }

            Button {
                appState.showSearchField.toggle()
                if !appState.showSearchField {
                    appState.transcriptSearchQuery = ""
                }
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(appState.showSearchField ? .teal : .secondary)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var recapLoadingBanner: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Generating Catch-Up Recap…")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.teal)
            Spacer()
        }
        .padding(10)
        .background(Color.teal.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func recapBanner(_ recap: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11))
                    .foregroundStyle(.teal)
                Text("Catch-Up Recap")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.teal)
                Spacer()
            }
            Text(recap)
                .font(.system(size: 12))
                .textSelection(.enabled)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.teal.opacity(0.28), lineWidth: 1)
        )
    }

    private var actionBar: some View {
        HStack(spacing: 8) {
            Button {
                appState.copyPlainText()
            } label: {
                Label("Copy Text", systemImage: "doc.on.doc")
            }
            .disabled(appState.currentRewindResult?.segments.isEmpty ?? true)

            Button {
                appState.copyMarkdown()
            } label: {
                Label("Copy Markdown", systemImage: "text.badge.checkmark")
            }
            .disabled(appState.currentRewindResult?.segments.isEmpty ?? true)

            if appState.settings.recapProvider != .disabled {
                Button {
                    appState.generateQuickRecap()
                } label: {
                    if appState.isGeneratingRecap {
                        ProgressView().controlSize(.mini)
                    } else {
                        Label("Catch-Up Recap", systemImage: "sparkles")
                    }
                }
                .disabled((appState.currentRewindResult?.segments.isEmpty ?? true) || appState.isGeneratingRecap)
            }

            Spacer()

            Button {
                appState.exportCurrentClipWAV()
            } label: {
                Label("Export .wav", systemImage: "square.and.arrow.up")
            }
            .disabled(appState.currentRewindResult?.audioSamples.isEmpty ?? true)

            Button {
                appState.clearCurrentTranscript()
            } label: {
                Label("Clear", systemImage: "xmark")
            }
        }
        .controlSize(.small)
        .buttonStyle(.bordered)
    }
}
