import AppKit
import EchoSpoolCore
import SwiftUI

struct AppFilterSettingsView: View {
    @ObservedObject var appState: AppState
    @State private var manualBundleID: String = ""

    var body: some View {
        Form {
            Section("Capture Mode") {
                Picker("Mode", selection: Binding(
                    get: { appState.settings.captureMode },
                    set: { appState.settings.captureMode = $0 }
                )) {
                    ForEach(CaptureMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.radioGroup)

                Text(appState.settings.captureMode.descriptionText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("RAM Buffer & Channels") {
                Picker("Buffer Duration", selection: Binding(
                    get: { appState.settings.bufferDuration },
                    set: { appState.settings.bufferDuration = $0 }
                )) {
                    ForEach(BufferDurationPreset.allCases) { preset in
                        Text("\(preset.displayName) (~\(String(format: "%.1f", preset.approximateRAMMegabytesPerStream)) MB / app)")
                            .tag(preset)
                    }
                }

                Stepper(
                    "Max Concurrent Apps: \(appState.settings.maxConcurrentApps)",
                    value: Binding(
                        get: { appState.settings.maxConcurrentApps },
                        set: { appState.settings.maxConcurrentApps = $0 }
                    ),
                    in: 1...8
                )

                Toggle("Separate \"You\" Microphone Buffer", isOn: Binding(
                    get: { appState.settings.micEnabled },
                    set: { appState.toggleMicrophoneChannel($0) }
                ))

                Toggle("Ignore macOS System Sounds & Notification Chimes", isOn: Binding(
                    get: { appState.settings.ignoreSystemSounds },
                    set: { appState.settings.ignoreSystemSounds = $0 }
                ))
            }

            Section("Pinned Apps (Used in Pinned Apps Only mode)") {
                bundleListView(
                    bundleIDs: appState.settings.pinnedBundleIDs,
                    onRemove: { id in appState.settings.togglePinned(bundleID: id) },
                    onAdd: { id in
                        if !appState.settings.pinnedBundleIDs.contains(id) {
                            appState.settings.togglePinned(bundleID: id)
                        }
                    }
                )
            }

            Section("Ignored Apps (Excluded from Auto & Global Mixdown)") {
                bundleListView(
                    bundleIDs: appState.settings.ignoredBundleIDs,
                    onRemove: { id in appState.settings.toggleIgnored(bundleID: id) },
                    onAdd: { id in
                        if !appState.settings.ignoredBundleIDs.contains(id) {
                            appState.settings.toggleIgnored(bundleID: id)
                        }
                    }
                )
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func bundleListView(
        bundleIDs: [String],
        onRemove: @escaping (String) -> Void,
        onAdd: @escaping (String) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(bundleIDs, id: \.self) { bundleID in
                HStack {
                    Text(displayName(for: bundleID))
                        .font(.system(size: 12.5, weight: .medium))
                    Text(bundleID)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        onRemove(bundleID)
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 8) {
                Menu("Add Running App…") {
                    let apps = runningGUIApps()
                    ForEach(apps, id: \.bundleID) { app in
                        Button("\(app.name) (\(app.bundleID))") {
                            onAdd(app.bundleID)
                        }
                    }
                }
                .controlSize(.small)

                TextField("com.example.app", text: $manualBundleID)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))
                    .frame(maxWidth: 200)

                Button("Add") {
                    let trimmed = manualBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    onAdd(trimmed)
                    manualBundleID = ""
                }
                .controlSize(.small)
                .disabled(manualBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.top, 4)
        }
    }

    private func displayName(for bundleID: String) -> String {
        if let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleID }),
           let name = app.localizedName
        {
            return name
        }
        return bundleID.components(separatedBy: ".").last ?? bundleID
    }

    private func runningGUIApps() -> [(name: String, bundleID: String)] {
        var seen: Set<String> = []
        var items: [(String, String)] = []
        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == .regular,
                  let bundleID = app.bundleIdentifier,
                  bundleID != Bundle.main.bundleIdentifier,
                  !seen.contains(bundleID)
            else { continue }
            seen.insert(bundleID)
            items.append((app.localizedName ?? bundleID, bundleID))
        }
        return items.sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
    }
}
