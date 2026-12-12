import EchoSpoolCore
import SwiftUI

struct ModelManagerView: View {
    @ObservedObject var appState: AppState
    var useSnapshotRendering: Bool = false
    @State private var localActionError: String?

    private let languageOptions: [(code: String?, label: String)] = [
        (nil, "Auto-Detect (English, German, Multilingual)"),
        ("en", "English (en)"),
        ("de", "German / Deutsch (de)"),
        ("es", "Spanish (es)"),
        ("fr", "French (fr)"),
        ("it", "Italian (it)"),
        ("ja", "Japanese (ja)"),
        ("zh", "Chinese (zh)"),
    ]

    var body: some View {
        Group {
            if useSnapshotRendering {
                sectionsContent
                    .padding(16)
            } else {
                ScrollView {
                    sectionsContent
                        .padding(16)
                }
            }
        }
    }

    private var sectionsContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsCard(title: "WhisperKit On-Device Models (Apple Neural Engine)") {
                VStack(spacing: 8) {
                    ForEach(WhisperModelPreset.allCases) { preset in
                        modelRow(preset)
                        if preset != WhisperModelPreset.allCases.last {
                            Divider().opacity(0.4)
                        }
                    }
                    Divider().opacity(0.4)
                    HStack {
                        Text("Storage Path")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("~/Library/Application Support/EchoSpool/Models")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }

            settingsCard(title: "Speed, Language & Speaker Diarization") {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Live Background Transcription (Instant 2m Rewind)", isOn: Binding(
                        get: { appState.settings.liveBackgroundTranscription },
                        set: { appState.settings.liveBackgroundTranscription = $0 }
                    ))

                    HStack {
                        Text("Transcription Language")
                            .font(.system(size: 12.5))
                        Spacer()
                        if useSnapshotRendering {
                            Text("Auto-Detect (EN / DE / Multilingual)")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        } else {
                            Picker("", selection: Binding(
                                get: { appState.settings.languageOverride },
                                set: { appState.settings.languageOverride = $0 }
                            )) {
                                ForEach(languageOptions, id: \.code) { opt in
                                    Text(opt.label).tag(opt.code)
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: 270)
                        }
                    }

                    Toggle("Identify Multiple Speakers (SpeakerKit Core ML)", isOn: Binding(
                        get: { appState.settings.diarizationEnabled },
                        set: { appState.settings.diarizationEnabled = $0 }
                    ))

                    HStack {
                        Text("Diarization Models")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if appState.isDownloadingDiarization {
                            ProgressView().controlSize(.small)
                            Text("Downloading…")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        } else if appState.modelManager.isDiarizationInstalled {
                            Text(EchoSpoolModelManager.formatByteCount(appState.modelManager.diarizationDiskSizeBytes))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Button("Delete") {
                                try? appState.modelManager.deleteDiarizationModels()
                            }
                            .controlSize(.small)
                        } else {
                            Button("Download SpeakerKit") {
                                appState.downloadDiarizationModels()
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }

            settingsCard(title: "Catch-Up Recap (For Meeting Questions)") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Recap Provider")
                            .font(.system(size: 12.5))
                        Spacer()
                        if useSnapshotRendering {
                            Text(appState.settings.recapProvider.displayName)
                                .font(.system(size: 12))
                                .foregroundStyle(.teal)
                        } else {
                            Picker("", selection: Binding(
                                get: { appState.settings.recapProvider },
                                set: { appState.settings.recapProvider = $0 }
                            )) {
                                ForEach(RecapProvider.allCases) { provider in
                                    Text(provider.displayName).tag(provider)
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: 270)
                        }
                    }

                    Toggle("Auto-Generate Catch-Up Recap on Rewind", isOn: Binding(
                        get: { appState.settings.autoRecapOnRewind },
                        set: { appState.settings.autoRecapOnRewind = $0 }
                    ))
                    .disabled(appState.settings.recapProvider == .disabled)

                    if appState.settings.recapProvider == .localOpenAICompatible {
                        TextField("Local OpenAI Base URL", text: Binding(
                            get: { appState.settings.localLLMEndpoint },
                            set: { appState.settings.localLLMEndpoint = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))

                        TextField("Model Name (e.g., llama3.2)", text: Binding(
                            get: { appState.settings.localLLMModel },
                            set: { appState.settings.localLLMModel = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                    }
                }
            }

            if let error = localActionError ?? appState.modelManager.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder
    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            content()
                .padding(12)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
        }
    }

    @ViewBuilder
    private func modelRow(_ preset: WhisperModelPreset) -> some View {
        let isSelected = appState.settings.selectedModelPreset == preset
        let isInstalled = appState.modelManager.installedModels.contains(preset) || (useSnapshotRendering && preset == .small)
        let progress = appState.modelManager.downloadProgress[preset]
        let diskBytes = appState.modelManager.diskSizeBytes(for: preset)

        HStack(spacing: 10) {
            Button {
                appState.settings.selectedModelPreset = preset
            } label: {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(preset.displayName)
                        .font(.system(size: 13, weight: .medium))
                    if isInstalled {
                        let badge = diskBytes.map { EchoSpoolModelManager.formatByteCount($0) } ?? "\(preset.estimatedSizeMB) MB Installed"
                        Text(badge)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.teal.opacity(0.16), in: Capsule())
                            .foregroundStyle(.teal)
                    } else {
                        Text("~\(preset.estimatedSizeMB) MB")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                Text(preset.badgeSubtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let progress {
                HStack(spacing: 8) {
                    ProgressView(value: progress)
                        .frame(width: 90)
                    Text("\(Int((progress * 100).rounded()))%")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
            } else if isInstalled {
                Button(role: .destructive) {
                    do {
                        try appState.modelManager.delete(preset: preset)
                        localActionError = nil
                    } catch {
                        localActionError = error.localizedDescription
                    }
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Delete downloaded model")
            } else {
                Button("Download") {
                    localActionError = nil
                    Task {
                        do {
                            _ = try await appState.modelManager.download(preset: preset)
                        } catch {
                            localActionError = error.localizedDescription
                        }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 2)
    }
}
