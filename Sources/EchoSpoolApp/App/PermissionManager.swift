import AppKit
import AVFoundation
import EchoSpoolCore
import Foundation

@MainActor
public enum PermissionManager {
    public static func openSystemAudioRecordingSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
            "x-apple.systempreferences:com.apple.preference.security",
        ]
        for raw in candidates {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    public static func openMicrophoneSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone",
            "x-apple.systempreferences:com.apple.preference.security",
        ]
        for raw in candidates {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    public static var microphoneAuthorized: Bool {
        MicCaptureEngine.authorizationStatus == .authorized
    }

    public static func requestMicrophoneIfNeeded() async -> Bool {
        await MicCaptureEngine.requestPermissionIfNeeded()
    }
}
