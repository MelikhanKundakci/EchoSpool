import AppKit
import Carbon
import EchoSpoolCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var appState: AppState

    var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }

            AppFilterSettingsView(appState: appState)
                .tabItem {
                    Label("Capture & Apps", systemImage: "app.badge.checkmark")
                }

            ModelManagerView(appState: appState)
                .tabItem {
                    Label("Models & ML", systemImage: "cpu")
                }

            privacyTab
                .tabItem {
                    Label("Privacy", systemImage: "lock.shield")
                }
        }
        .frame(width: 650, height: 560)
    }

    private var generalTab: some View {
        Form {
            Section("Global Rewind Shortcut") {
                HotkeyRecorderRow(
                    keyCode: Binding(
                        get: { appState.settings.hotkeyKeyCode },
                        set: { appState.settings.hotkeyKeyCode = $0 }
                    ),
                    modifiers: Binding(
                        get: { appState.settings.hotkeyModifiers },
                        set: { appState.settings.hotkeyModifiers = $0 }
                    )
                )

                Text("Pressing the hotkey anywhere on your Mac opens the floating Rewind HUD above active apps without stealing workspace focus.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("About EchoSpool") {
                LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0")
                LabeledContent("License", value: "Mozilla Public License 2.0 (MPL-2.0)")
                LabeledContent("Audio Engine", value: "Core Audio Process Taps (No Virtual Drivers)")
            }
        }
        .formStyle(.grouped)
    }

    private var privacyTab: some View {
        Form {
            Section("RAM-Only Guarantee") {
                LabeledContent("Current RAM Usage", value: appState.formattedRAMFootprint)
                LabeledContent("Continuous Disk Recording", value: "0 bytes (RAM-only ring buffers)")
                LabeledContent("Auto-Wipe Triggers", value: "App Quit & macOS System Sleep")

                HStack {
                    Button("Wipe All RAM Buffers Now", role: .destructive) {
                        appState.tapCoordinator.wipeAllBuffers()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                }
            }

            Section("macOS Permissions") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("System Audio Recording Only")
                            .font(.system(size: 12.5, weight: .medium))
                        Text("Required for Core Audio Process Taps. Does not require Screen Recording.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Open System Settings") {
                        PermissionManager.openSystemAudioRecordingSettings()
                    }
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Microphone Access (Optional)")
                            .font(.system(size: 12.5, weight: .medium))
                        Text("Only used when the separate \"You\" microphone buffer is enabled.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Open Mic Settings") {
                        PermissionManager.openMicrophoneSettings()
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct HotkeyRecorderRow: View {
    @Binding var keyCode: UInt32
    @Binding var modifiers: UInt32
    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        HStack {
            Text("Rewind HUD Hotkey")
            Spacer()
            Button {
                toggleRecording()
            } label: {
                Text(isRecording ? "Press shortcut…" : HotkeyManager.displayString(keyCode: keyCode, modifiers: modifiers))
                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isRecording ? Color.teal.opacity(0.22) : Color.primary.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)

            Button("Reset") {
                stopRecording()
                keyCode = UInt32(kVK_ANSI_R)
                modifiers = UInt32(cmdKey | shiftKey)
            }
            .controlSize(.small)
        }
        .onDisappear {
            stopRecording()
        }
    }

    private func toggleRecording() {
        if isRecording {
            stopRecording()
            return
        }
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stopRecording()
                return nil
            }
            let carbonMods = HotkeyManager.carbonModifiers(from: event.modifierFlags)
            guard carbonMods != 0 else { return nil }
            keyCode = UInt32(event.keyCode)
            modifiers = carbonMods
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}
